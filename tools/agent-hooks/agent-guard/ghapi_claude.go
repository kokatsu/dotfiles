package main

// gh-api モード: Claude Code の `gh api` が GET を明示した読み取りだと証明できた
// ときだけ allow を返す PreToolUse 判定。証明できなければ ask へ落とす。ただし
// メソッドの書き忘れと、展開が旗を持ち込める書き方は deny にする。ask の理由は
// ユーザーにしか見えず、deny の理由だけが Claude に届くので、deny なら Claude が
// -X GET を足したり展開を引用したりして自分で再実行できる。
//
// 判定は生文字列ではなく AST の argv に対して行う。値の中身が旗に見えるだけの
// 読み取り (`--jq '… -X DELETE …'`) を ask にせず、展開が旗を持ち込める形
// (`gh api "$@"`) を allow にしないためである。
//
// settings.json の `if: "Bash(gh api *)"` が入口なので、この判定が走る時点で
// `gh api` があるか、Claude Code がコマンドを解析できなかったかのどちらかである。
// 後者では gh api の無い入力も届くため、判定を出さない経路を残す。
//
// codex モードの GH_API_METHOD (ghapi.go) とは引数の走査を共有し、判定を分ける。
// GET 以外の読めるメソッドを認めず、コマンド位置の gh だけを見る。wrapper も banned モードより
// 少ない種類しか剥がさない。剥がさない wrapper は間接呼び出しとして ask になり、
// 剥がす種類を増やすと allow が増える。

import (
	"regexp"
	"strings"

	"mvdan.cc/sh/v3/syntax"

	"agent-hooks/agent-guard/rules"
)

// 値を取らない短オプション。これ以外の文字は知らないオプションとして ask にする。
const ghAPIShortBool = "i"

var ghAPILongBool = map[string]bool{
	"allow-escape-sequences": true, "help": true, "include": true, "paginate": true,
	"silent": true, "slurp": true, "verbose": true,
}

// -f/--raw-field は明示した GET ではクエリ文字列になるので、ここに入れない。
// -F は @path でローカルファイルを、--input は GET でもボディを送る。
var ghAPILongBody = map[string]bool{"field": true, "input": true}

const (
	ghAPIBodyReason       = "gh api: body-bearing flag (-f/-F/--field/--raw-field/--input) implies POST"
	ghAPINonLiteralReason = `gh api: an expanded argument could add a flag — write flag names literally and double-quote each expansion as its own word (gh api -X GET "repos/$repo" -H "$h"); start an endpoint with a literal path, not an expansion`
	ghAPIIndirectReason   = "gh api: indirect invocation (eval / sh -c / xargs) — confirm intent"
	ghAPIUnreadableReason = "gh api: an expanded word hides what runs — confirm intent"
	ghAPIUnparsedReason   = "gh api: could not parse this command as bash — confirm intent"
	ghAPINoMethodReason   = "gh api: no explicit HTTP method — re-run with -X GET for a read"
	ghAPIHostReason       = "gh api: the request may go to a host other than github.com (--hostname or a full URL) — confirm intent"
	ghAPIAllowReason      = "gh api: explicit GET"
)

var (
	ghAPIText   = regexp.MustCompile(`\bgh[` + rules.SpaceClass + `]+api\b`)
	apiWordText = regexp.MustCompile(`\bapi\b`)
)

type ghAPIDecision struct {
	decision string // allow / ask / deny
	reason   string
}

func ghAPIMethodReason(verb *string) string {
	v := "?"
	if verb != nil {
		v = *verb
	}
	return "gh api: HTTP method override to '" + v + "' (not GET) — confirm intent"
}

// 束ねた短いオプションを左から見る。verb は X の値。
func ghAPIShortReason(opt ghAPIOption, verb *string) string {
	for _, c := range opt.flags {
		if !strings.ContainsRune(ghAPIShortBool, c) {
			return "gh api: unknown flag '-" + string(c) + "' — confirm intent"
		}
	}
	switch {
	case opt.is("F"):
		return ghAPIBodyReason
	case opt.is("X") && !isGet(verb):
		return ghAPIMethodReason(verb)
	}
	return ""
}

// 展開を含む語。語分割が起きず、字面で読めた頭が旗でなければオペランドであり、
// 展開しても旗にはならない。旗なら、読めた頭から旗を見分けて理由を具体化する。
// 値を取る旗まで読めていれば展開はその値にしかならないので、そこで安全になる。
// 2 つ目の戻り値は -f/--raw-field を読んだかどうか。
func ghAPIExpansionReason(arg ghAPIArg) (string, bool) {
	opt := arg.opt
	switch {
	case arg.word.splittable || arg.word.prefix == "":
		return ghAPINonLiteralReason, false
	case !arg.isFlag():
		return "", false
	case opt.long:
		switch {
		case ghAPILongBody[opt.name]:
			return ghAPIBodyReason, false
		case opt.name == "method":
			return ghAPIMethodReason(nil), false
		// = の前で字面が尽きると、展開が名前を伸ばすか、空なら次の語を値に食わせる。
		case opt.glued && ghAPILongValue[opt.name]:
			return "", opt.name == "raw-field"
		}
		return ghAPINonLiteralReason, false
	}
	if reason := ghAPIShortReason(opt, arg.value()); reason != "" {
		return reason, false
	}
	// 真偽値の文字だけで字面が尽きたなら展開が X や F を足せる。値を取る文字で
	// 尽きたなら、空の展開で値を失った旗が次の語を食う。
	if opt.name == "" || !opt.glued {
		return ghAPINonLiteralReason, false
	}
	return "", opt.is("f")
}

// gh api の後ろの argv を歩き、読み取りと証明できなければ理由を返す。
func ghAPIArgvReason(words []ghAPIWord) string {
	sawGet := false
	rawField := false
	leaves := false
	for _, arg := range scanGhAPIArgs(words) {
		opt := arg.opt
		switch arg.kind {
		case ghAPIEndpoint:
			leaves = leaves || arg.mayLeave()
			continue
		case ghAPIExpansion:
			if !arg.isFlag() {
				leaves = leaves || mayBeURL(arg.word.prefix)
			}
			reason, raw := ghAPIExpansionReason(arg)
			if reason != "" {
				return reason
			}
			rawField = rawField || raw
			leaves = leaves || strings.HasPrefix(arg.word.prefix, "--hostname=")
			continue
		}

		if opt.long {
			if ghAPILongBody[opt.name] {
				return ghAPIBodyReason
			}
			if !ghAPILongValue[opt.name] && !ghAPILongBool[opt.name] {
				return "gh api: unknown flag '--" + opt.name + "' — confirm intent"
			}
			if opt.name == "method" && !isGet(arg.value()) {
				return ghAPIMethodReason(arg.value())
			}
		} else if reason := ghAPIShortReason(opt, arg.value()); reason != "" {
			return reason
		}
		sawGet = sawGet || opt.is("method") || opt.is("X")
		rawField = rawField || opt.is("raw-field") || opt.is("f")
		if opt.is("hostname") {
			host := arg.value()
			leaves = leaves || host == nil || *host != "github.com"
		}
		if opt.takesValue() && !opt.glued && !arg.eatsValue() {
			return ghAPINonLiteralReason
		}
	}

	// メソッドを書かない -f は gh が POST に切り替える。
	if !sawGet && rawField {
		return ghAPIBodyReason
	}
	if !sawGet {
		return ghAPINoMethodReason
	}
	if leaves {
		return ghAPIHostReason
	}
	return ""
}

// banned モードの unwrap より少ない wrapper だけを剥がす。コマンド名を
// commandName で正規化しないので、/usr/bin/gh や =gh は gh と読まない。
func ghAPIStripWrappers(args []string) []string {
	for len(args) > 0 {
		switch args[0] {
		case "command":
			args = stripCommandOpts(args[1:])
		case "env":
			args = stripEnvOpts(args[1:])
		case "sudo", "doas":
			args = stripSudoOpts(args[1:])
		case "exec":
			args = stripExecOpts(args[1:])
		case "builtin":
			args = args[1:]
			if len(args) > 0 && args[0] == "--" {
				args = args[1:]
			}
		default:
			return args
		}
	}
	return args
}

// gh api を自分の argv の外へ隠している呼び出し。中身を読めないので ask にする。
func hidesGhAPI(texts []string) bool {
	for i, text := range texts {
		if ghAPIText.MatchString(text) || text == "gh" && i+1 < len(texts) && texts[i+1] == "api" {
			return true
		}
	}
	return false
}

// jsSlice は JavaScript の Array.prototype.slice の位置の解釈で、負の値は末尾から
// 数える。env -S は語を分割して増やすので、剥がした後の語数が元より多くなり、
// 下の offset が負になる。その負の位置で argv を切った結果を
// ghapi_claude_cases_test.go の M 群が固定している。
func jsSlice(n, i int) int {
	if i < 0 {
		return max(n+i, 0)
	}
	return min(i, n)
}

// allow はコマンド全体の確認を飛ばすので、gh api と並ぶ部分も副作用が無いと
// 証明できなければならない。引数をどう与えても書き込みも実行もしないコマンドだけを
// 置く。printf (-v で変数を書く)、date (--set)、sort (-o)、rg (--pre)、find、awk、
// sed は入れない。test と [ は引数の形を ghAPISafeTest で確かめる。
var ghAPICompanions = map[string]bool{
	"cat": true, "cut": true, "echo": true, "false": true, "grep": true, "head": true,
	"jq": true, "sleep": true, "tail": true, "tr": true, "true": true, "wc": true,
}

// bash は名前の添字や算術比較の被演算子を算術式として評価し、その中の $(…) を
// 実行する (`test -v 'a[$(cmd)0]'`、`[[ 'a[$(cmd)0]' -eq 1 ]]`)。値に置いた文字列でも
// 起きるので、評価の入口になる演算子と展開の形をすべて断つ。
func ghAPISafeTest(args []*syntax.Word) bool {
	// 引数の数で形が決まるので、語を増減させる展開は認めない。引用の中の $(…) は
	// 1 語のままなので通す。loose の splittable はこれも分割扱いにする。
	if ghAPIHasGlob(args[1:]) {
		return false
	}
	words := make([]ghAPIWord, len(args))
	for i, arg := range args {
		words[i] = readWordInfo(arg).loose()
		for _, part := range arg.Parts {
			switch part := part.(type) {
			case *syntax.Lit, *syntax.SglQuoted:
			case *syntax.DblQuoted:
				for _, inner := range part.Parts {
					if exp, ok := inner.(*syntax.ParamExp); ok && exp.Param != nil &&
						(exp.Param.Value == "@" || exp.Param.Value == "*") {
						return false
					}
				}
			default:
				return false
			}
		}
	}
	lit := func(w ghAPIWord) string {
		if w.literal == nil {
			return "\x00"
		}
		return *w.literal
	}
	ops := words[1:]
	if lit(words[0]) == "[" {
		if len(ops) == 0 || lit(ops[len(ops)-1]) != "]" {
			return false
		}
		ops = ops[:len(ops)-1]
	}
	// 引数の数で形が決まる (POSIX test)。1 個なら空でないかの判定だけになる。
	switch len(ops) {
	case 0, 1:
		return true
	case 2:
		op := lit(ops[0])
		return op == "-z" || op == "-n" || op == "!"
	case 3:
		op := lit(ops[1])
		return op == "=" || op == "==" || op == "!="
	}
	return false
}

func ghAPISafeParamExp(p *syntax.ParamExp) bool {
	// ${!x} と ${a[i]} は値を名前や添字として評価し、${x@P} は値を展開し直す。
	if p.Excl || p.Index != nil || p.Slice != nil || p.Names != 0 || p.Flags != nil ||
		p.NestedParam != nil || p.Modifiers != nil {
		return false
	}
	if p.Exp == nil {
		return true
	}
	switch p.Exp.Op {
	case syntax.DefaultUnset, syntax.DefaultUnsetOrNull, syntax.AlternateUnset, syntax.AlternateUnsetOrNull,
		syntax.RemSmallSuffix, syntax.RemLargeSuffix, syntax.RemSmallPrefix, syntax.RemLargePrefix:
		return true
	}
	return false
}

// zsh ではこれらへの代入が PATH などの配列を書き換える。
var ghAPITiedNames = map[string]bool{
	"cdpath": true, "fpath": true, "mailpath": true, "manpath": true, "module_path": true, "path": true,
}

// 大文字を含む名前は環境変数として子に渡りうるので認めない。
func ghAPISafeName(name string) bool {
	return name == strings.ToLower(name) && !ghAPITiedNames[name]
}

func ghAPISafeAssigns(assigns []*syntax.Assign) bool {
	for _, a := range assigns {
		if !ghAPISafeName(a.Name.Value) || a.Index != nil {
			return false
		}
	}
	return true
}

// 引用されていない glob はファイル名に展開され、語の数も中身も作業ディレクトリ
// 次第になる (`-v` や `--method=DELETE` という名前のファイル)。^ # ~ は zsh の
// EXTENDED_GLOB で glob になる。
func ghAPIHasGlob(words []*syntax.Word) bool {
	for _, word := range words {
		for _, part := range word.Parts {
			if lit, ok := part.(*syntax.Lit); ok && strings.ContainsAny(lit.Value, "*?[{^#~") {
				return true
			}
		}
	}
	return false
}

// `--` の後ろの語は ghAPIArgvReason が見ないので、置換の出力が URL に入る。
// `-- "repos/o/r?q=$(cat ~/.ssh/id_rsa)"` は秘密を GET で送れる。
func ghAPIHasSubst(call *syntax.CallExpr) bool {
	found := false
	syntax.Walk(call, func(node syntax.Node) bool {
		switch node.(type) {
		case *syntax.CmdSubst, *syntax.ProcSubst:
			found = true
		}
		return !found
	})
	return found
}

// /dev/null への出力と fd の複製だけを認める。`>& file` はファイルへ書くので、
// 複製先は数字か - に限る。
func ghAPISafeRedirect(r *syntax.Redirect) bool {
	target := readWordInfo(r.Word).text
	if target == nil {
		return false
	}
	switch r.Op {
	case syntax.RdrOut, syntax.AppOut, syntax.RdrAll, syntax.AppAll, syntax.ClbOut:
		return *target == "/dev/null"
	case syntax.DplOut, syntax.DplIn:
		return *target == "-" || *target != "" && strings.Trim(*target, "0123456789") == ""
	}
	return false
}

// 前置きの wrapper が環境を書き換える形 (`env PATH=/x gh api`, `env -S'PATH=/x gh api'`)。
func ghAPISetsEnv(texts []string) bool {
	for _, text := range texts {
		if text == "gh" {
			return false
		}
		if strings.Contains(text, "=") {
			return true
		}
	}
	return false
}

// ghCalls は ghAPIDecide が読み取りと確かめた gh api 呼び出し。知らない構文は
// 安全と証明できないので、型の許可リストで歩く。
func ghAPIOnlySafe(file *syntax.File, ghCalls map[*syntax.CallExpr]bool) bool {
	safe := true
	syntax.Walk(file, func(node syntax.Node) bool {
		if !safe {
			return false
		}
		switch node := node.(type) {
		case nil, *syntax.File, *syntax.Comment, *syntax.BinaryCmd, *syntax.Block, *syntax.Subshell,
			*syntax.IfClause, *syntax.WhileClause, *syntax.ForClause,
			*syntax.TimeClause, *syntax.TestClause, *syntax.ParenTest, *syntax.Word, *syntax.Lit,
			*syntax.SglQuoted, *syntax.DblQuoted, *syntax.CmdSubst, *syntax.Redirect:
		case *syntax.BinaryTest:
			switch node.Op {
			case syntax.AndTest, syntax.OrTest, syntax.TsMatchShort, syntax.TsMatch, syntax.TsNoMatch:
			default:
				safe = false
			}
		case *syntax.UnaryTest:
			safe = node.Op == syntax.TsEmpStr || node.Op == syntax.TsNempStr || node.Op == syntax.TsNot
		case *syntax.Stmt:
			for _, r := range node.Redirs {
				safe = safe && ghAPISafeRedirect(r)
			}
		case *syntax.ParamExp:
			safe = ghAPISafeParamExp(node)
		case *syntax.WordIter:
			// for と select のループ変数も代入になる。
			safe = ghAPISafeName(node.Name.Value)
		case *syntax.Assign:
			// 中身は CallExpr 側で確かめ、値の語は続けて歩く。
		case *syntax.CallExpr:
			switch {
			case len(node.Args) == 0:
				safe = ghAPISafeAssigns(node.Assigns)
			case len(node.Assigns) > 0:
				safe = false
			case ghCalls[node]:
				safe = !ghAPIHasSubst(node) && !ghAPIHasGlob(node.Args)
			default:
				name := readWordInfo(node.Args[0]).text
				switch {
				case name == nil:
					safe = false
				case *name == "test" || *name == "[":
					safe = ghAPISafeTest(node.Args)
				default:
					safe = ghAPICompanions[*name]
				}
			}
		default:
			safe = false
		}
		return safe
	})
	return safe
}

func ghAPIDecide(file *syntax.File, requireReadOnly bool) (ghAPIDecision, bool) {
	seen := false
	mayBeAPI := false
	reason := ""
	ghCalls := map[*syntax.CallExpr]bool{}
	setReason := func(r string) {
		if reason == "" {
			reason = r
		}
	}

	// 採用される理由は走査順の先頭なので、順序自体が仕様。deny と ask が入れ替わる
	// 形は ghapi_claude_cases_test.go の J 群が固定している。
	syntax.Walk(file, func(node syntax.Node) bool {
		call, ok := node.(*syntax.CallExpr)
		if !ok || len(call.Args) == 0 {
			return true
		}
		words := make([]ghAPIWord, len(call.Args))
		texts := make([]string, len(call.Args))
		for i, arg := range call.Args {
			words[i] = readWordInfo(arg).loose()
			texts[i] = wordText(arg)
		}
		for i, text := range texts {
			if apiWordText.MatchString(text) ||
				words[i].literal != nil && *words[i].literal == "gh" && i+1 < len(words) && words[i+1].literal == nil {
				mayBeAPI = true
			}
		}
		stripped := ghAPIStripWrappers(texts)
		offset := len(texts) - len(stripped)

		// wordText は展開を空文字へ潰すので、剥がす語数も何のコマンドかも、読めない
		// 語をまたいだ時点で当てにならない。`env -u $V gh api r` は V が 2 語以上へ
		// 割れれば別のコマンドを走らせるし、`$CMD api r -X DELETE` の頭は gh になりうる。
		for _, word := range words[:jsSlice(len(words), offset+1)] {
			if word.literal == nil {
				setReason(ghAPIUnreadableReason)
				return true
			}
		}

		isGh := len(stripped) > 0 && (stripped[0] == "gh" || requireReadOnly && commandName(stripped[0]) == "gh")
		// gh は api より前に置いた API 用のフラグも受け付ける。
		if requireReadOnly && isGh && len(stripped) > 1 && strings.HasPrefix(stripped[1], "-") {
			switch sub, ok := ghSubcommandAfterFlags(words[offset+1:]); {
			case !ok:
				mayBeAPI = true
				setReason(ghAPIUnreadableReason)
				return true
			case sub == "api":
				mayBeAPI = true
				setReason("gh api: place api immediately after gh so its arguments can be checked")
				return true
			}
		}
		// サブコマンドの位置が展開なら gh api になりうる。`gh a${P}i r -X DELETE`。
		if sub := offset + 1; isGh && sub >= 0 && sub < len(words) && words[sub].literal == nil {
			setReason(ghAPIUnreadableReason)
			return true
		}

		if isGh && len(stripped) > 1 && stripped[1] == "api" {
			seen = true
			if !ghAPISetsEnv(texts) {
				ghCalls[call] = true
			}
			setReason(ghAPIArgvReason(words[jsSlice(len(words), offset+2):]))
			return true
		}
		if hidesGhAPI(stripped) {
			setReason(ghAPIIndirectReason)
		}
		return true
	})

	// gh api と無関係なコマンドに ask を返すと、確認を減らすためのフックが確認を増やす。
	// 生の文字列でなく wordText で探すのは、a"pi" や行継続を挟んだ ap\<改行>i も
	// bash では api になるため。字面の gh の直後が展開なら api になりうるので残す。
	// gh まで展開に隠した形はここで抜けるが、フックが無い場合と同じ扱いになる。
	switch {
	case !seen && !mayBeAPI:
		return ghAPIDecision{}, false
	case reason == ghAPINoMethodReason, reason == ghAPINonLiteralReason:
		return ghAPIDecision{"deny", reason}, true
	case reason != "":
		return ghAPIDecision{"ask", reason}, true
	// 並ぶ部分を証明できない読み取りは判定を出さず、通常の確認に任せる。
	case seen && ghAPIOnlySafe(file, ghCalls):
		return ghAPIDecision{"allow", ghAPIAllowReason}, true
	case seen && requireReadOnly:
		return ghAPIDecision{"ask", "gh api: accompanying operations are not proven read-only"}, true
	}
	return ghAPIDecision{}, false
}

// ghSubcommandAfterFlags は cobra の stripFlags と同じく、= を含まない値付きフラグの
// 次の語を値として飛ばし、最初の非フラグ語をサブコマンドとする。フラグかサブコマンドに
// なりうる語が読めないか、値が複数語へ割れうるなら ok を偽にする。
func ghSubcommandAfterFlags(words []ghAPIWord) (string, bool) {
	i, ok := ghSubcommandIndex(words)
	if !ok || i < 0 {
		return "", ok
	}
	return *words[i].literal, true
}

// ghSubcommandIndex はサブコマンドの位置を返す。無ければ -1。
func ghSubcommandIndex(words []ghAPIWord) (int, bool) {
	for i := 0; i < len(words); i++ {
		if words[i].literal == nil {
			return -1, false
		}
		word := *words[i].literal
		switch {
		case word == "--":
			if i+1 < len(words) && words[i+1].literal == nil {
				return -1, false
			}
			if i+1 < len(words) {
				return i + 1, true
			}
			return -1, true
		case !strings.HasPrefix(word, "-") || word == "-":
			return i, true
		case strings.Contains(word, "="), word == "--help", word == "--version", word == "-h":
		case strings.HasPrefix(word, "--"), len(word) == 2:
			if i+1 < len(words) && words[i+1].splittable {
				return -1, false
			}
			i++
		}
	}
	return -1, true
}

// checkGhAPI は判定を返す。判定を出さないなら false。
func checkGhAPI(command string) (ghAPIDecision, bool) {
	file, err := parse(command)
	if err != nil {
		// 解析できないコマンドにも if ゲートは反応する。gh api が見当たらなければ
		// 判定する対象が無いので黙って通す。
		if ghAPIText.MatchString(command) {
			return ghAPIDecision{"ask", ghAPIUnparsedReason}, true
		}
		return ghAPIDecision{}, false
	}
	return ghAPIDecide(file, false)
}

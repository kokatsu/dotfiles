package main

// GH_API_METHOD: gh api の呼び出しに、値の読める HTTP メソッドの明示をちょうど
// 1 つ求める。GH_API_GET: その GET を github.com の読み取りに留める。
// .config/codex/rules/managed.rules は `gh api -X GET` で始まる呼び出しを確認なしに
// サンドボックスの外で走らせるので、その接頭辞の後ろで中身を変えさせない。
// どちらも codex モードだけの判定で、Claude Code には gh-api モード
// (ghapi_claude.go) があるので banned モードでは飛ばす。
//
// 呼び出しはコマンド位置や wrapper を読まず、字面の gh と api (または読めない
// 語) が並んだ所とみなす。一覧にない wrapper が前に付いても見落とさない代わりに、
// `echo gh api r` も拒否する。
//
// 語の読み取りと引数の走査 (scanGhAPIArgs) は gh-api モードと共有し、判定だけを
// 分ける。

import (
	"regexp"
	"slices"
	"strings"

	"mvdan.cc/sh/v3/syntax"
)

// gh api の短オプションで値を取る文字。取り違えると束の解釈が壊れる。真偽値を
// 入れると `-iF a=b` の F が i に食われて POST が素通りするので、`gh api --help` が
// 値を取ると書いている文字だけを入れる。
const ghAPIShortValue = "FHXqpft"

var ghAPILongValue = map[string]bool{
	"cache": true, "field": true, "header": true, "hostname": true, "input": true,
	"jq": true, "method": true, "preview": true, "raw-field": true, "template": true,
}

// 語の文字列 (wordText) だけでは分からない、展開についての情報。
type wordInfo struct {
	literal    bool   // 展開もグロブも含まない
	splittable bool   // 語分割かグロブで別の語を増やしうる
	prefix     string // 最初の展開かグロブより前の、bash が渡す字面
	// グロブを字面とみなした読み。text は展開を含まなければ bash が渡す字面で、
	// 含めば nil。
	text       *string
	textPrefix string
	splits     bool
	// env -S が展開を含む文字列を分割して作った語。字面として並べて呼び出しを
	// 見つけるが、値は信用しない。
	unsure bool
	subst  bool // コマンド置換かプロセス置換を含む
}

func readWordInfo(word *syntax.Word) wordInfo {
	info := wordInfo{literal: true}
	known, expanded := true, false
	add := func(s string) {
		if known {
			info.prefix += s
		}
		if !expanded {
			info.textPrefix += s
		}
	}
	expand := func(splits bool) {
		info.literal, known, expanded = false, false, true
		info.splits = info.splits || splits
		info.splittable = info.splittable || splits
	}
	unquoted := func(s string) string { return unescape(s, func(byte) bool { return true }) }
	for _, part := range word.Parts {
		switch part := part.(type) {
		case *syntax.Lit:
			value := unquoted(part.Value)
			// 引用の外の glob とブレース展開は、ファイル名や複数の語に置き換わる。
			if at := expansionAt(part.Value); at >= 0 {
				if known {
					info.prefix += unquoted(part.Value[:at])
				}
				if !expanded {
					info.textPrefix += value
				}
				info.literal, known, info.splittable = false, false, true
				continue
			}
			add(value)
		case *syntax.SglQuoted:
			if part.Dollar {
				expand(false)
			} else {
				add(part.Value)
			}
		case *syntax.DblQuoted:
			for _, inner := range part.Parts {
				switch inner := inner.(type) {
				case *syntax.Lit:
					add(unescape(inner.Value, func(c byte) bool { return strings.IndexByte("$`\"\\", c) >= 0 }))
				case *syntax.ParamExp:
					// "$@" と添字つきは引用の中でも複数語に増える。
					expand(inner.Param != nil && (inner.Param.Value == "@" || inner.Param.Value == "*") || inner.Index != nil)
				case *syntax.CmdSubst:
					info.subst = true
					expand(true)
				default:
					expand(true)
				}
			}
		case *syntax.CmdSubst, *syntax.ProcSubst:
			info.subst = true
			expand(true)
		default:
			expand(true)
		}
	}
	if !expanded {
		text := info.textPrefix
		info.text = &text
	}
	return info
}

var braceExpansion = regexp.MustCompile(`^\{[^{}]*(,|\.\.)[^{}]*\}`)

// 引用の外の Lit の値で、エスケープされていない glob の文字 (* ? [) か
// ブレース展開が始まる位置。無ければ -1。
func expansionAt(raw string) int {
	for i := 0; i < len(raw); i++ {
		switch raw[i] {
		case '\\':
			i++
		case '*', '?', '[':
			return i
		case '{':
			if braceExpansion.MatchString(raw[i:]) {
				return i
			}
		}
	}
	return -1
}

func readWordInfos(words []*syntax.Word) []wordInfo {
	infos := make([]wordInfo, len(words))
	for i, word := range words {
		infos[i] = readWordInfo(word)
	}
	return infos
}

// alignScripts と同じく、ラッパーを剥がした後の引数を元の語の末尾と揃えて
// 情報を引き継ぐ。stripWrappers は先頭を commandName で書き換えるので、その語は
// commandName を通して比べ、字面だけを剥がした後のものにする。basename が偶然
// 重なった別の語 (`env -C /d/view -S 'gh repo view'`) もここで一致するため。
// env -S の分割で作られた語は元の語と一致しない。
// それらは字面として扱い、元の語に展開があるか、自身が $ を含むなら unsure にする。
// env -S は自分でも ${VAR} を展開するため。
func alignInfos(words []string, infos []wordInfo, rest []string) []wordInfo {
	allLiteral := true
	for _, info := range infos {
		allLiteral = allLiteral && info.literal
	}
	out := make([]wordInfo, len(rest))
	for i, arg := range rest {
		if k := len(words) - len(rest) + i; k >= 0 && (words[k] == arg || commandName(words[k]) == arg) {
			out[i] = infos[k]
			if words[k] != arg && out[i].text != nil {
				out[i].text = &arg
			}
			continue
		}
		out[i] = wordInfo{
			literal: true,
			prefix:  arg,
			text:    &arg,
			unsure:  !allLiteral || strings.Contains(arg, "$"),
		}
	}
	return out
}

// gh api の後ろの語を、走査のために読んだもの。
type ghAPIWord struct {
	literal    *string // 字面として読めるならその文字列
	prefix     string
	splittable bool
}

// gh-api モードの読み。グロブは字面のまま読み、allow だけを ghAPIHasGlob が断る。
func (info wordInfo) loose() ghAPIWord {
	return ghAPIWord{info.text, info.textPrefix, info.splits}
}

// codex と Pi の読み。グロブと、env -S が作った値の分からない語を字面として読まない。
func (info wordInfo) strict() ghAPIWord {
	word := ghAPIWord{prefix: info.prefix, splittable: info.splittable}
	if info.literal && !info.unsure {
		word.literal = info.text
	}
	return word
}

func strictWords(infos []wordInfo) []ghAPIWord {
	out := make([]ghAPIWord, len(infos))
	for i, info := range infos {
		out[i] = info.strict()
	}
	return out
}

// オプションの語か、展開を含む語の字面の頭を、pflag と同じく読んだもの。
type ghAPIOption struct {
	long bool
	// 長いオプションの名前。束ねた短いオプションでは、最初の値を取る文字で、
	// 無ければ空。
	name  string
	flags string // 束ねた短いオプションで、name より前の文字
	value string // = の後ろか、値を取る文字の後ろの字面
	glued bool   // 値が同じ語に付いている
}

func parseGhAPIOption(text string) ghAPIOption {
	if strings.HasPrefix(text, "--") {
		name, value, glued := strings.Cut(text[2:], "=")
		return ghAPIOption{long: true, name: name, value: value, glued: glued}
	}
	cluster := text[1:]
	for i, c := range cluster {
		if strings.ContainsRune(ghAPIShortValue, c) {
			rest := cluster[i+1:]
			return ghAPIOption{name: string(c), flags: cluster[:i], value: rest, glued: rest != ""}
		}
	}
	return ghAPIOption{flags: cluster}
}

// name が 1 文字なら短いオプションの文字、それ以外なら長いオプションの名前と比べる。
func (opt ghAPIOption) is(name string) bool {
	return opt.name == name && opt.long == (len(name) > 1)
}

func (opt ghAPIOption) takesValue() bool {
	if opt.long {
		return ghAPILongValue[opt.name]
	}
	return opt.name != ""
}

type ghAPIArgKind int

const (
	ghAPIEndpoint ghAPIArgKind = iota
	ghAPIExpansion
	ghAPIOptionArg
)

// gh api の後ろの語を、判定せずに分けた 1 項目。-- の後ろの語はすべてエンドポイント。
type ghAPIArg struct {
	kind ghAPIArgKind
	word ghAPIWord
	// オプションの語か、- で始まる展開の語の字面の頭を読んだもの。
	opt ghAPIOption
	// 値を同じ語に持たないオプションが、値として食った次の語。末尾なら nil。
	next *ghAPIWord
}

// 次の語の値。同じ語に付いた値が先。読めなければ nil。
func (arg ghAPIArg) value() *string {
	if arg.opt.glued {
		return &arg.opt.value
	}
	if arg.next != nil {
		return arg.next.literal
	}
	return nil
}

// 値として食った語が語分割を起こすなら、値の後ろにオプションを残せる。
// `-H $H` は H="x -X DELETE" なら 3 語に増える。
func (arg ghAPIArg) eatsValue() bool {
	return arg.next == nil || !arg.next.splittable
}

func (arg ghAPIArg) isFlag() bool {
	return strings.HasPrefix(arg.word.prefix, "-")
}

// 語順のまま返す。モードごとの判定は先頭から畳み、それぞれの所で打ち切る。
func scanGhAPIArgs(words []ghAPIWord) []ghAPIArg {
	var out []ghAPIArg
	endOfOptions := false
	for i := 0; i < len(words); i++ {
		word := words[i]
		arg := ghAPIArg{word: word}
		switch {
		case endOfOptions:
		case word.literal == nil:
			arg.kind = ghAPIExpansion
			if arg.isFlag() {
				arg.opt = parseGhAPIOption(word.prefix)
			}
		case *word.literal == "--":
			endOfOptions = true
			continue
		case strings.HasPrefix(*word.literal, "-") && *word.literal != "-":
			arg.kind = ghAPIOptionArg
			arg.opt = parseGhAPIOption(*word.literal)
			if arg.opt.takesValue() && !arg.opt.glued && i+1 < len(words) {
				i++
				arg.next = &words[i]
			}
		}
		out = append(out, arg)
	}
	return out
}

// エンドポイントが github.com の外を指しうるか。
func (arg ghAPIArg) mayLeave() bool {
	if arg.word.literal != nil {
		return isURL(*arg.word.literal)
	}
	return mayBeURL(arg.word.prefix)
}

func isGet(verb *string) bool {
	return verb != nil && strings.EqualFold(*verb, "GET")
}

// gh api の後ろの語から読んだ指定。
type ghAPIArgs struct {
	methods []string // 読めたメソッド指定の値
	// 読めないメソッド指定があるか、展開がメソッドの指定を持ち込める。
	unreadable bool
	// GET の読み取りを外へ広げる指定。ボディ (--input、-F/--field) と、github.com
	// 以外への送信 (--hostname、完全な URL)。
	widens bool
}

// 展開を含む語が、-- より前でオプションとしてメソッドを持ち込めないなら true。
func optionSafe(arg ghAPIArg) bool {
	opt := arg.opt
	switch {
	case arg.word.splittable || arg.word.prefix == "":
		return false
	case !arg.isFlag():
		return true
	// 名前まで読めていて、メソッド以外の値を取るなら、展開はその値にしかならない。
	case opt.long:
		return opt.glued && !opt.is("method") && ghAPILongValue[opt.name]
	// 真偽値の文字だけで字面が尽きたなら、展開が X を足せる。値を取る文字で
	// 尽きたなら、空の展開で値を失った旗が次の語を食う。
	default:
		return opt.name != "" && !opt.is("X") && opt.glued
	}
}

// 展開を含む語では、展開より前の字面で同じことを見る。
func widensGet(arg ghAPIArg) bool {
	switch {
	case !arg.isFlag():
		return isURL(arg.word.prefix)
	}
	return arg.opt.is("input") || arg.opt.is("field") || arg.opt.is("hostname") || arg.opt.is("F")
}

func isURL(text string) bool {
	lower := strings.ToLower(text)
	return strings.HasPrefix(lower, "http://") || strings.HasPrefix(lower, "https://")
}

// 展開を含む語の字面の頭 (prefix) から、展開後に完全な URL になりうるか。
func mayBeURL(prefix string) bool {
	lower := strings.ToLower(prefix)
	return isURL(lower) || strings.HasPrefix("http://", lower) || strings.HasPrefix("https://", lower)
}

func readGhAPIArgs(words []ghAPIWord) ghAPIArgs {
	var out ghAPIArgs
	method := func(v *string) {
		if v == nil || *v == "" {
			out.unreadable = true
			return
		}
		out.methods = append(out.methods, *v)
	}
	for _, arg := range scanGhAPIArgs(words) {
		opt := arg.opt
		switch arg.kind {
		case ghAPIEndpoint:
			out.widens = out.widens || arg.mayLeave()
		case ghAPIExpansion:
			out.widens = out.widens || widensGet(arg)
			if !optionSafe(arg) {
				out.unreadable = true
				return out
			}
			out.widens = out.widens || !arg.isFlag() && mayBeURL(arg.word.prefix)
		case ghAPIOptionArg:
			out.widens = out.widens || opt.is("input") || opt.is("field") || opt.is("F")
			switch {
			case opt.is("method"), opt.is("X"):
				method(arg.value())
			case opt.is("hostname"):
				host := arg.value()
				out.widens = out.widens || host == nil || *host != "github.com"
			case opt.takesValue() && !opt.glued && !arg.eatsValue():
				out.unreadable = true
				return out
			}
		}
	}
	return out
}

// 字面の gh と、字面の api または読めない語が並んだ所を呼び出しの開始とする。
// 各呼び出しは次の呼び出しの手前まで。後ろの呼び出しの -X GET を借りないため。
// 読めない語の前の gh はオプションの値でもありうるので、そこで区切った読みと
// 区切らない読みのどちらでも判定する。判定が無ければ ""。
func ghAPIVerdict(texts []string, infos []wordInfo) verdict {
	var starts []int
	for i := 0; i+1 < len(texts); i++ {
		if infos[i].literal && commandName(texts[i]) == "gh" &&
			(!infos[i+1].literal || texts[i+1] == "api") {
			starts = append(starts, i)
		}
	}
	for k, start := range starts {
		var ends []int
		for _, s := range starts[k+1:] {
			ends = append(ends, s)
			if infos[s+1].literal {
				break
			}
		}
		if len(ends) == 0 || !infos[ends[len(ends)-1]+1].literal {
			ends = append(ends, len(texts))
		}
		for _, end := range ends {
			if v := ghAPICallVerdict(infos[start+2 : end]); v != "" {
				return v
			}
		}
	}
	return ""
}

func ghAPICallVerdict(infos []wordInfo) verdict {
	if slices.ContainsFunc(infos, func(info wordInfo) bool { return info.unsure }) {
		return "GH_API_METHOD"
	}
	// 複数のメソッド指定では最後の指定が効くので、`-X GET … -X DELETE` は
	// managed.rules の `gh api -X GET` に一致したまま DELETE を送る。
	// Pi は GH_API_METHOD を飛ばすので、GET が外へ広がる判定を先に返す。
	args := readGhAPIArgs(strictWords(infos))
	isGet := func(m string) bool { return strings.EqualFold(m, "GET") }
	switch {
	case args.widens && slices.ContainsFunc(args.methods, isGet):
		return "GH_API_GET"
	case args.unreadable || len(args.methods) != 1:
		return "GH_API_METHOD"
	}
	return ""
}

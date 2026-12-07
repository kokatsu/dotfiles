package main

// コマンド名に紐づく禁止規則。シェルの AST を歩いて見る。区切り文字の正規表現
// では改行・then/do・ラッパー・バッククォートを覆えないためである。
//
// 採用するのは最初の判定 1 つだけで、その順序は testdata/verdict-precedence-cases.txt
// が固定している。GIT_AUTHOR_*/GIT_COMMITTER_* 由来の 2 系統はコマンド中の位置に
// 関係なく先行し、コマンドごとの判定だけが AST の文書順で決まる。

import (
	"regexp"
	"slices"
	"strconv"
	"strings"

	"mvdan.cc/sh/v3/syntax"
)

type verdict string

var verdictMessages = map[verdict]string{
	"RM":               "Use gomi instead of rm",
	"EVAL":             "Refuse eval. Review the command and run it directly instead.",
	"SHRED":            "Refuse shred. Confirm intent and run manually.",
	"PKILL_F":          "Refuse pkill -f: it pattern-matches every command line, including this harness and its live servers. Kill by a recorded PID or use the tool's own stop command.",
	"KILLALL":          "Refuse killall. Kill by a recorded PID or use the tool's own stop command.",
	"KILL_ALL":         "Refuse kill with pid -1: it signals every process the user can signal, including this harness. Kill by a recorded PID.",
	"MKFS":             "Refuse mkfs. Run manually if intentional.",
	"DD_DEV":           "Refuse dd writing to a device. Run manually if intentional.",
	"CHMOD_R_777":      "Refuse chmod -R 777. Use a tighter mode.",
	"CHMOD_777_ROOT":   "Refuse chmod 777 /. Scope the path.",
	"GREP_R":           "Use rg instead of grep -r/-R (recursive grep). rg respects .gitignore and ~/.config/ripgrep/ripgreprc glob excludes.",
	"NO_VERIFY":        "Refuse git --no-verify: the hooks are the repository's checks. If a hook fails, fix the cause, or ask the user.",
	"FORCE_PUSH":       "Refuse force pushes, including --force-with-lease. Keep the published commits: add a commit or merge the base branch, or ask the user.",
	"GIT_PUSH":         "Pi cannot request approval for git commands that send data or read credentials (push, send-pack, subtree, send-email, credential). Ask the user to run it.",
	"GIT_SUBCOMMAND":   "git: aliases, external commands and commands run through xargs cannot be checked in Pi. Use the built-in command an alias expands to, or ask the user to run it.",
	"GIT_CLEAN":        "Refuse git clean -fd/-fx (destructive). Inspect untracked files first.",
	"GIT_RESET_HARD":   "Refuse git reset --hard to anything but HEAD. Confirm intent and run manually.",
	"SHALLOW":          "Refuse shallow git fetch/pull (--depth/--shallow-*) because it makes the existing repository shallow. Use a temporary shallow clone (git clone --depth), or fetch normally. --deepen/--unshallow remain allowed.",
	"GIT_OUTPUT":       "Refuse git diff/log/show --output: Codex runs these Git commands outside the sandbox without asking, so the file write would escape it. Print to stdout instead.",
	"GIT_IDENTITY":     "Don't set or override Git identity. ~/.config/git/config.local resolves it per directory via includeIf, and user.useConfigOnly makes Git fail loudly where no entry matches. Ask the user instead of choosing a value.",
	"HERDR_INPUT":      herdrInputMessage,
	"GH_API_METHOD":    "gh api: give exactly one literal HTTP method (-X GET for a read) and start an expanded endpoint with a literal path; if this is not a gh call, quote the words.",
	"GH_API_GET":       "gh api -X GET runs without approval, so it must stay a read on github.com: drop --input, -F/--field and --hostname, and give an endpoint path instead of a full URL. For anything else, use another method so Codex asks for approval; Pi cannot ask, so ask the user to run it.",
	"GH_FLAGS_API":     "gh api: place api immediately after gh, as a command of its own, so its arguments can be checked.",
	"GH_API_SCRIPT":    "gh api inside a shell script string or heredoc cannot be approved in Pi. Run gh api -X GET directly, or ask the user to run it.",
	"GH_SUBCOMMAND":    "gh: aliases, extensions and commands run through xargs cannot be checked. Use the built-in command an alias expands to (gh pr checkout, not gh co), and ask the user to run extensions.",
	"GH_AUTH":          "gh auth: Pi cannot touch gh credentials (auth status -t and auth token print the token). Ask the user to run it.",
	"GH_WRITE":         "gh: Pi cannot request approval, and this gh command may change GitHub or local gh state. Use a read-only gh command, or ask the user to run it.",
	"FIND_DELETE":      "Refuse find -delete. Use find ... -exec gomi {} + instead, so the files stay recoverable.",
	"NPM_BIOME":        "Refuse running the npm package named biome (npx, bunx, pnpm dlx, npm exec): it is an unrelated env-var manager, not the Biome formatter. Run biome from PATH (Nix) directly.",
	"SHELL_UNCHECKED":  "Refuse a shell whose script cannot be checked: read from a pipe or a file redirect, or built from a command or process substitution. Run the commands directly, pass them in a quoted heredoc, or run a script file by path.",
	"SHELL_C_UNPARSED": "Refuse sh -c with a command string that does not parse as shell: it cannot be checked, and the shell runs the lines before the error. Run the commands directly instead.",
	"GLOB_EXEC":        "Refuse zsh glob qualifiers that run code (e:...: or +cmd). List the files first, then run the command on them directly.",
	"GLOBAL_INSTALL":   "Refuse installing tools outside Nix (npm/bun/deno/mise -g, brew install, pip, pipx, uv tool, cargo/go/gem install, nix profile add, nix-env -i). Add the package to home.packages in nix/home/packages.nix of the dotfiles flake and run `home-manager switch`, or use `nix shell nixpkgs#foo` / `nix run` for a one-off. For a project's virtualenv, ask the user to run the install.",
	"RG_STDIN":         "rg without a path searches stdin when stdin is readable; in a non-interactive tool call stdin can be a socket that never closes, so rg hangs. Name the directories to search, or add `< /dev/null` to search the current directory.",
}

var shortOpt = regexp.MustCompile(`^-[A-Za-z0-9]`)

func isASCIIAlnum(c byte) bool {
	return 'A' <= c && c <= 'Z' || 'a' <= c && c <= 'z' || '0' <= c && c <= '9'
}

func hasFlag(args, flags []string) bool {
	return slices.ContainsFunc(args, func(a string) bool {
		return slices.ContainsFunc(flags, func(f string) bool {
			return a == f || strings.HasPrefix(a, f+"=")
		})
	})
}

var gitGlobalValueOpts = map[string]bool{
	"-C":            true,
	"-c":            true,
	"--git-dir":     true,
	"--work-tree":   true,
	"--namespace":   true,
	"--config-env":  true,
	"--attr-source": true,
}

func skipGitGlobals(args []string) []string {
	for len(args) > 0 {
		switch {
		case gitGlobalValueOpts[args[0]]:
			args = drop(args, 2)
		case strings.HasPrefix(args[0], "-"):
			args = args[1:]
		default:
			return args
		}
	}
	return args
}

// 短オプション束のフラグ文字を、最初の値を取る文字まで読む。"git clean -fed" の
// "d" は -e の付属値でありフラグではない。英数字以外も走査を止めるので、
// 付属値に記号が入っていても ("-fofoo-bar") 手前のフラグは隠せない。
func clusterFlags(cluster, argChars string) string {
	for i := 0; i < len(cluster); i++ {
		c := cluster[i]
		if strings.IndexByte(argChars, c) >= 0 || !isASCIIAlnum(c) {
			return cluster[:i]
		}
	}
	return cluster
}

// pathspec 区切りの "--" までを歩き、その手前の語と、区切りより後ろの語を返す。
// 値を別に取るオプションの値を先に落とすので、値そのものが "--" でも区切りとは
// 読まれない ("git clean -e -- -fd")。
func gitOpts(args, valOpts []string, argChars string) (out, tail []string) {
	for len(args) > 0 {
		head := args[0]
		switch {
		case slices.ContainsFunc(valOpts, func(o string) bool {
			return head == o || len(head) > 2 && strings.HasPrefix(head, "--") && strings.HasPrefix(o, head)
		}),
			shortOpt.MatchString(head) && clusterEats(head[1:], argChars):
			out = append(out, head)
			args = drop(args, 2)
		case head == "--":
			return out, args[1:]
		default:
			out = append(out, head)
			args = args[1:]
		}
	}
	return out, nil
}

// オプションの走査は "--" で止まる。"-R" という名前のファイルはフラグに見えない。
func optsBeforeDdash(args []string) []string {
	if end := slices.Index(args, "--"); end >= 0 {
		return args[:end]
	}
	return args
}

var attachedValue = regexp.MustCompile(`=` + jsDot + `*$`)

// GNU getopt_long と git parse-options は曖昧でない限り長オプションの前置を
// 受け付ける ("--rec" は --recursive)。付属した =value は比較前に落とす。
func isAbbrevOf(token, full string, minLen int) bool {
	t := token
	if loc := attachedValue.FindStringIndex(token); loc != nil {
		t = token[:loc[0]]
	}
	return len(t) >= minLen && strings.HasPrefix(full, t)
}

// --- grep ----------------------------------------------------------------

type grepCluster int

const (
	grepPlain grepCluster = iota
	grepRecursiveFlag
	grepEatsNext
)

// "--" でオプションが終わる。-e/-f (パターン) と -d/-D (動作) の値はデータなので、
// 別語でも付属でも束の末尾でも読み飛ばす。束の中でそれらより前に現れた r/R だけが
// 再帰を意味する。数字は束に残す ("-n2r" は文脈行数つきの再帰)。
func grepClusterVerdict(cluster string) grepCluster {
	for i := 0; i < len(cluster); i++ {
		switch cluster[i] {
		case 'r', 'R':
			return grepRecursiveFlag
		case 'e', 'f', 'd', 'D':
			if i == len(cluster)-1 {
				return grepEatsNext
			}
			return grepPlain
		}
	}
	return grepPlain
}

var grepClusterArg = regexp.MustCompile(`^-[A-Za-z0-9]+$`)

func grepRecursive(args []string) bool {
	for len(args) > 0 {
		head := args[0]
		switch {
		case head == "--":
			return false
		case isAbbrevOf(head, "--recursive", 5) ||
			isAbbrevOf(head, "--dereference-recursive", 5):
			return true
		case !strings.Contains(head, "=") &&
			(isAbbrevOf(head, "--regexp", 5) ||
				head == "--file" ||
				isAbbrevOf(head, "--devices", 5) ||
				isAbbrevOf(head, "--directories", 5)):
			args = drop(args, 2)
		case grepClusterArg.MatchString(head):
			switch grepClusterVerdict(head[1:]) {
			case grepRecursiveFlag:
				return true
			case grepEatsNext:
				args = drop(args, 2)
			default:
				args = args[1:]
			}
		default:
			args = args[1:]
		}
	}
	return false
}

// --- rg -------------------------------------------------------------------

// 値を取るオプション。rg は長いオプションの省略形を受け付けない。
const rgShortValue = "efEmjgdtTABCMr"

var rgLongValue = map[string]bool{
	"--regexp": true, "--file": true, "--encoding": true, "--max-count": true, "--threads": true,
	"--glob": true, "--max-depth": true, "--type": true, "--type-not": true, "--after-context": true,
	"--before-context": true, "--context": true, "--max-columns": true, "--replace": true,
	"--pre": true, "--pre-glob": true, "--dfa-size-limit": true, "--engine": true,
	"--regex-size-limit": true, "--iglob": true, "--ignore-file": true, "--max-filesize": true,
	"--type-add": true, "--type-clear": true, "--color": true, "--colors": true,
	"--context-separator": true, "--field-context-separator": true, "--field-match-separator": true,
	"--hostname-bin": true, "--hyperlink-format": true, "--path-separator": true,
	"--sort": true, "--sortr": true, "--generate": true,
}

// パターンを取らず、標準入力も読まないモード。
var rgNoSearch = map[string]bool{
	"--files": true, "--type-list": true, "--help": true, "--version": true,
	"--pcre2-version": true, "--generate": true,
}

// rg はパスを渡されないと、標準入力が読める状態ならそれを検索する。展開を含む
// 語があると語の数が決まらないので、読まないものとして通す。
func rgReadsStdin(args []string, infos []wordInfo) bool {
	if slices.ContainsFunc(infos, func(info wordInfo) bool { return !info.literal || info.unsure }) {
		return false
	}
	patternGiven := false
	var operands []string
	for i := 0; i < len(args); i++ {
		a := args[i]
		switch {
		case a == "--":
			operands = append(operands, args[i+1:]...)
			i = len(args)
		case strings.HasPrefix(a, "--"):
			name, _, attached := strings.Cut(a, "=")
			if rgNoSearch[name] {
				return false
			}
			if name == "--regexp" || name == "--file" {
				patternGiven = true
			}
			if rgLongValue[name] && !attached {
				i++
			}
		case len(a) > 1 && a[0] == '-':
			for j := 1; j < len(a); j++ {
				if a[j] == 'h' || a[j] == 'V' {
					return false
				}
				if strings.IndexByte(rgShortValue, a[j]) >= 0 {
					if a[j] == 'e' || a[j] == 'f' {
						patternGiven = true
					}
					if j == len(a)-1 {
						i++
					}
					break
				}
			}
		default:
			operands = append(operands, a)
		}
	}
	if patternGiven {
		return len(operands) == 0
	}
	return len(operands) == 1
}

// --- git identity ---------------------------------------------------------

// identity は ~/.config/git/config.local の includeIf が決め、合致しなければ
// user.useConfigOnly が失敗させる。リポジトリごとに設定するものは何もない。
// セクションとキーは大文字小文字を区別しない。
func isIdentityKey(token string) bool {
	t := strings.ToLower(token)
	return t == "user.email" || t == "user.name"
}

func isIdentityAssignment(token string) bool {
	t := strings.ToLower(token)
	return strings.HasPrefix(t, "user.email=") || strings.HasPrefix(t, "user.name=")
}

var configValueOpts = map[string]bool{
	"-f":        true,
	"--file":    true,
	"--blob":    true,
	"-t":        true,
	"--type":    true,
	"--default": true,
	"--comment": true,
	"--value":   true,
}

// git config の、値を別語で取るオプションを落とす。その値をキーや書き込みの印と
// 取り違えないようにする。
func configOperands(args []string) []string {
	var out []string
	for len(args) > 0 {
		switch {
		case configValueOpts[args[0]]:
			args = drop(args, 2)
		case strings.HasPrefix(args[0], "-"):
			args = args[1:]
		default:
			out = append(out, args[0])
			args = args[1:]
		}
	}
	return out
}

// 書き込みは identity キーの後ろに値があるか ("git config user.email x"、
// "git config set user.email x")、削除・追加のオプションで名指しされた場合。
// キーの後ろに何もなければ読み取り ("git config --get user.email")。
func configIdentityWrite(rest []string) bool {
	ops := configOperands(rest)
	i := slices.IndexFunc(ops, isIdentityKey)
	if i == -1 {
		return false
	}
	head := strings.ToLower(ops[0])
	return slices.Contains([]string{"set", "add", "unset", "unset-all", "replace-all"}, head) ||
		slices.ContainsFunc(rest, func(a string) bool {
			return slices.Contains([]string{"--unset", "--unset-all", "--replace-all", "--add"}, a)
		}) ||
		len(ops) > i+1
}

// git -c user.email=... と --config-env=user.email=VAR は一回の実行だけ identity を
// 変える。skipGitGlobals がオプションと値を落とす前に見る。
func gitGlobalIdentity(args []string) bool {
	for len(args) > 0 {
		head := args[0]
		lower := strings.ToLower(head)
		switch {
		case head == "-c" || head == "--config-env":
			if len(args) > 1 && isIdentityAssignment(args[1]) {
				return true
			}
			args = drop(args, 2)
		case strings.HasPrefix(lower, "-cuser.email=") || strings.HasPrefix(lower, "-cuser.name="):
			return true
		case strings.HasPrefix(head, "--config-env="):
			if isIdentityAssignment(head[len("--config-env="):]) {
				return true
			}
			args = args[1:]
		case strings.HasPrefix(head, "-"):
			args = args[1:]
		default:
			return false
		}
	}
	return false
}

// --- git サブコマンド -----------------------------------------------------

func valueOptsFor(sub string) ([]string, string) {
	switch sub {
	case "clean":
		return []string{"-e", "--exclude"}, "e"
	case "fetch", "pull":
		return []string{
			"--upload-pack",
			"-o",
			"--server-option",
			"--negotiation-tip",
			"--refmap",
			"-j",
			"--jobs",
			"--depth",
			"--shallow-since",
			"--shallow-exclude",
		}, "jo"
	case "push":
		return []string{"--receive-pack", "--exec", "--repo", "-o", "--push-option"}, "o"
	case "commit":
		return []string{
			"-m", "--message", "-F", "--file", "-C", "--reuse-message", "-c", "--reedit-message",
			"--author", "--date", "--cleanup", "--fixup", "--squash", "-t", "--template", "--trailer",
			"--pathspec-from-file",
		}, "mFCct"
	case "merge":
		return []string{"-m", "--message", "-F", "--file", "-s", "--strategy", "-X", "--strategy-option", "--cleanup", "--into-name"}, "mFsX"
	default:
		return nil, ""
	}
}

var identityFragment = regexp.MustCompile(`user\.(email|name)`)

func gitVerdict(args []string) verdict {
	if gitGlobalIdentity(args) {
		return "GIT_IDENTITY"
	}

	rest := skipGitGlobals(args)
	if len(rest) == 0 {
		return ""
	}

	sub := rest[0]
	valOpts, valChars := valueOptsFor(sub)
	// "--" の後ろは全て pathspec/refspec なので、フラグの走査は区切りの手前だけを
	// 見る。"--force" という名前のパスをフラグと読まないためである。
	opts, tail := gitOpts(rest[1:], valOpts, valChars)

	// 先頭が + の refspec はその ref だけを強制更新し、--mirror は remote の ref を
	// ローカルに合わせて上書き・削除する。
	if sub == "push" && (slices.ContainsFunc(opts, func(a string) bool {
		return isAbbrevOf(a, "--force-with-lease", 7) || isAbbrevOf(a, "--mirror", 4) ||
			(shortOpt.MatchString(a) && strings.Contains(clusterFlags(a[1:], "o"), "f")) ||
			strings.HasPrefix(a, "+")
	}) || slices.ContainsFunc(tail, func(a string) bool { return strings.HasPrefix(a, "+") })) {
		return "FORCE_PUSH"
	}

	// "--no-veri" より短いと --no-verbose と区別できない。-n が --no-verify なのは
	// commit だけで、push -n は --dry-run である。commit の -u と -S は値を同じ語に
	// 付けて取る ("-uno"、"-Sjohn") ので、そこで束の走査を止める。
	if slices.Contains([]string{"commit", "push", "merge", "rebase"}, sub) &&
		slices.ContainsFunc(opts, func(a string) bool {
			return isAbbrevOf(a, "--no-verify", 9) ||
				sub == "commit" && shortOpt.MatchString(a) && strings.Contains(clusterFlags(a[1:], valChars+"uS"), "n")
		}) {
		return "NO_VERIFY"
	}

	if sub == "clean" {
		var letters strings.Builder
		for _, a := range opts {
			if shortOpt.MatchString(a) {
				letters.WriteString(clusterFlags(a[1:], "e"))
			}
		}
		if slices.ContainsFunc(opts, func(a string) bool { return isAbbrevOf(a, "--force", 3) }) {
			letters.WriteString("f")
		}
		l := letters.String()
		if strings.Contains(l, "f") && (strings.Contains(l, "d") || strings.Contains(l, "x")) {
			return "GIT_CLEAN"
		}
	}

	// 名前で過去や remote を指す形は列挙しきれない (@~1、FETCH_HEAD、ハッシュ) ので、
	// 現在の HEAD を指す形だけを通す。
	if sub == "reset" && slices.ContainsFunc(opts, func(a string) bool { return isAbbrevOf(a, "--hard", 4) }) &&
		slices.ContainsFunc(opts, func(a string) bool {
			return !strings.HasPrefix(a, "-") && a != "HEAD" && a != "@"
		}) {
		return "GIT_RESET_HARD"
	}

	// 最短の長さは、fetch の他のオプション (--deepen、--update-head-ok) と区別できる長さ。
	if (sub == "fetch" || sub == "pull") && slices.ContainsFunc(opts, func(a string) bool {
		return isAbbrevOf(a, "--depth", 5) || isAbbrevOf(a, "--shallow-since", 11) ||
			isAbbrevOf(a, "--shallow-exclude", 11) || isAbbrevOf(a, "--update-shallow", 10)
	}) {
		return "SHALLOW"
	}

	if (sub == "diff" || sub == "log" || sub == "show") && hasFlag(opts, []string{"--output"}) {
		return "GIT_OUTPUT"
	}

	if sub == "config" && configIdentityWrite(rest[1:]) {
		return "GIT_IDENTITY"
	}

	// --author が authorship を書き換えるのは、それを記録するコマンドだけ。
	// "git log --author" は絞り込みなので通す。
	if (sub == "commit" || sub == "am") &&
		slices.ContainsFunc(opts, func(a string) bool { return isAbbrevOf(a, "--author", 4) }) {
		return "GIT_IDENTITY"
	}

	// これらはコマンドを 1 つの文字列で受け取る。parser は 1 語として扱うので、
	// 下の identity 検査までは届かない。文字列の中の断片で見る。ここに identity の
	// キーを渡す正当な用途はない。
	if (sub == "rebase" || sub == "filter-branch" || sub == "bisect") &&
		slices.ContainsFunc(opts, func(a string) bool {
			return strings.Contains(a, "--author") || identityFragment.MatchString(strings.ToLower(a))
		}) {
		return "GIT_IDENTITY"
	}

	return ""
}

// --- コマンド単位の判定 ---------------------------------------------------

func shellVariant(shell string) (syntax.LangVariant, bool) {
	switch shell {
	case "sh", "bash", "dash", "ash":
		return syntax.LangBash, true
	case "zsh":
		return syntax.LangZsh, true
	case "ksh", "mksh":
		return syntax.LangMirBSDKorn, true
	}
	return 0, false
}

// シェルの引数から、-c に渡した文字列かスクリプトのファイルの位置を探す。無ければ
// -1。そこから先はスクリプトの引数なので見ない。-o/-O は値を取り、束
// ("-eo pipefail") の末尾にあっても次の語を食べる。fromStdin は、シェルが
// スクリプトを標準入力から読むか (-c もファイルも無い、-s、`-`)。
func shellScript(args []string) (index int, hasC, fromStdin bool) {
	stdinFlag := false
	for i := 0; i < len(args); i++ {
		a := args[i]
		switch {
		case a == "--version" || a == "--help":
			return -1, false, false
		case a == "-" && !hasC:
			return -1, false, true
		case a == "--" || a == "-":
			if i+1 < len(args) {
				return i + 1, hasC, stdinFlag && !hasC
			}
			return -1, hasC, !hasC
		case a == "--rcfile" || a == "--init-file":
			i++
		case strings.HasPrefix(a, "--"):
		case len(a) > 1 && (a[0] == '-' || a[0] == '+'):
			if a[0] == '-' {
				hasC = hasC || strings.Contains(a[1:], "c")
				stdinFlag = stdinFlag || strings.Contains(a[1:], "s")
			}
			if last := a[len(a)-1]; last == 'o' || last == 'O' {
				i++
			}
		default:
			return i, hasC, stdinFlag && !hasC
		}
	}
	return -1, hasC, !hasC
}

func shellCommandString(args []string) (int, bool) {
	i, hasC, _ := shellScript(args)
	return i, hasC && i >= 0
}

// ラッパーを剥がした後の引数は元の語の末尾と並びが揃うので、末尾から数えて
// scriptText を対応づける。env -S が分割して作った語は元の語と一致しないので、
// 分割後の文字列をそのまま使う。
func alignScripts(words, scripts, rest []string) []string {
	out := make([]string, len(rest))
	for i, arg := range rest {
		out[i] = arg
		if k := len(words) - len(rest) + i; k >= 0 && words[k] == arg {
			out[i] = scripts[k]
		}
	}
	return out
}

type embedded struct {
	words, scripts []string
	infos          []wordInfo
}

// 実行するコマンドの範囲を start から終端の手前まで取り出す。find は ";" か
// "{} +" で、fd は ";" で終わり、終端が無ければ末尾まで。返す添字は終端の位置。
func embeddedSpan(cmd string, rest, scripts []string, infos []wordInfo, start int) (embedded, int) {
	end := start
	for end < len(rest) && rest[end] != ";" &&
		!(cmd == "find" && rest[end] == "+" && end > start && rest[end-1] == "{}") {
		end++
	}
	return embedded{rest[start:end], scripts[start:end], infos[start:end]}, end
}

// 値を 1 つ取る find の条件とオプション。値が "-exec" や "-delete" でも
// アクションと読まないよう読み飛ばす。-newerXY と -anewer などは名前の形で見る。
var findValueOpts = map[string]bool{
	"-name": true, "-iname": true, "-path": true, "-ipath": true,
	"-wholename": true, "-iwholename": true, "-regex": true, "-iregex": true,
	"-lname": true, "-ilname": true, "-type": true, "-xtype": true,
	"-user": true, "-group": true, "-uid": true, "-gid": true,
	"-perm": true, "-size": true, "-mtime": true, "-atime": true,
	"-ctime": true, "-Btime": true, "-mmin": true, "-amin": true,
	"-cmin": true, "-Bmin": true, "-used": true, "-links": true,
	"-inum": true, "-samefile": true, "-maxdepth": true, "-mindepth": true,
	"-fstype": true, "-context": true, "-fprint": true, "-fprint0": true,
	"-fls": true, "-printf": true, "-regextype": true, "-files0-from": true,
	"-flags": true, "-D": true,
}

// find の式を走査し、-exec/-execdir/-ok/-okdir が実行するコマンドと、
// アクションとしての -delete があるかを返す。条件の値と、実行するコマンドの
// 引数は式として読まない。
func findActions(rest, scripts []string, infos []wordInfo) ([]embedded, bool) {
	var subs []embedded
	deletes := false
	for i := 0; i < len(rest); i++ {
		a := rest[i]
		switch {
		case a == "-exec" || a == "-execdir" || a == "-ok" || a == "-okdir":
			var sub embedded
			sub, i = embeddedSpan("find", rest, scripts, infos, i+1)
			subs = append(subs, sub)
		case a == "-delete":
			deletes = true
		case a == "-fprintf":
			i += 2
		case findValueOpts[a] || strings.HasPrefix(a, "-newer") || strings.HasSuffix(a, "newer"):
			i++
		}
	}
	return subs, deletes
}

// fd の短オプションのうち値を取るもの。束の中でこれより後ろは値になる。
const fdValueShort = "dEteSojcC"

// fd の -x/--exec/-X/--exec-batch が実行するコマンドを返す。値が付属した形
// (--exec=CMD、-xCMD) では付属した 1 語だけがコマンドで、後ろの語は fd の引数に
// 戻る。"--" の後ろはパターンとパスなので、オプションとして読まない。
func fdCommands(rest, scripts []string, infos []wordInfo) []embedded {
	var subs []embedded
	oneWord := func(cmd string) {
		subs = append(subs, embedded{[]string{cmd}, []string{cmd}, []wordInfo{{}}})
	}
	for i := 0; i < len(rest); i++ {
		a := rest[i]
		switch {
		case a == "--":
			return subs
		case a == "-x" || a == "--exec" || a == "-X" || a == "--exec-batch":
			var sub embedded
			sub, i = embeddedSpan("fd", rest, scripts, infos, i+1)
			subs = append(subs, sub)
		case strings.HasPrefix(a, "--exec=") || strings.HasPrefix(a, "--exec-batch="):
			oneWord(a[strings.Index(a, "=")+1:])
		case strings.HasPrefix(a, "-") && !strings.HasPrefix(a, "--"):
			for j := 1; j < len(a); j++ {
				if strings.IndexByte(fdValueShort, a[j]) >= 0 {
					break
				}
				if a[j] == 'x' || a[j] == 'X' {
					if j+1 < len(a) {
						oneWord(a[j+1:])
					} else {
						var sub embedded
						sub, i = embeddedSpan("fd", rest, scripts, infos, i+1)
						subs = append(subs, sub)
					}
					break
				}
			}
		}
	}
	return subs
}

// npm の "biome" は Biome とは無関係なパッケージで、実行すると ~/.biome を作る。
// Biome 本体は @biomejs/biome。ランナーの引数のどこかに biome の指定があれば止める。
// npm の config はどれも "--key value" で渡せるので、値を取るオプションを数え上げて
// オペランドを特定することはできない。-p/--package が biome 以外だけを入れるなら、
// biome はその bin の名前である。--package を読むのは npm exec では "--" まで、
// npx などでは最初のオペランドまでで、その後ろは実行するコマンドの引数になる。
// オプションの値をオペランドと読むと範囲が狭まり、止める側に倒れる。
// Deno は "npm:biome" の形でも受け取り、deno run ではそれがスクリプトになるので、
// deno の語に指定子が現れたら位置を問わず止める。
func isNpmBiome(spec string) bool {
	spec = strings.TrimPrefix(spec, "npm:")
	return spec == "biome" || strings.HasPrefix(spec, "biome@")
}

func runsNpmBiome(cmd string, rest []string) bool {
	if (cmd == "deno" || cmd == "dx") && slices.ContainsFunc(rest, func(a string) bool {
		return strings.HasPrefix(a, "npm:") && isNpmBiome(a)
	}) {
		return true
	}
	args, untilDdash, ok := npmRunnerArgs(cmd, rest)
	if !ok {
		return false
	}
	var packages []string
scan:
	for i := 0; i < len(args); i++ {
		a := args[i]
		switch {
		case a == "--":
			break scan
		case (a == "-p" || a == "--package") && i+1 < len(args):
			packages = append(packages, args[i+1])
			i++
		case strings.HasPrefix(a, "--package="):
			packages = append(packages, a[len("--package="):])
		case !untilDdash && !strings.HasPrefix(a, "-"):
			break scan
		}
	}
	if len(packages) > 0 {
		return slices.ContainsFunc(packages, isNpmBiome)
	}
	return slices.ContainsFunc(args, isNpmBiome)
}

// npx は npm exec、pnpx は pnpm dlx、dx は deno x の別名。
func npmRunnerArgs(cmd string, rest []string) (args []string, untilDdash, ok bool) {
	switch {
	case cmd == "npx" || cmd == "pnpx" || cmd == "bunx" || cmd == "dx":
		return rest, false, true
	case cmd == "npm" && len(rest) > 0 && (rest[0] == "exec" || rest[0] == "x"):
		return rest[1:], true, true
	case cmd == "pnpm" && len(rest) > 0 && rest[0] == "dlx",
		cmd == "deno" && len(rest) > 0 && rest[0] == "x":
		return rest[1:], false, true
	}
	return nil, false, false
}

func isHerdrInput(rest []string) bool {
	if len(rest) < 2 {
		return false
	}
	switch rest[0] {
	case "agent":
		return rest[1] == "prompt" || rest[1] == "send-keys"
	case "pane":
		return rest[1] == "send-text" || rest[1] == "send-keys" || rest[1] == "run"
	}
	return false
}

var (
	pkillFull   = regexp.MustCompile(`^-[A-Za-z]*f`)
	chmodRecurs = regexp.MustCompile(`^-[a-zA-Z]*R`)
)

// scripts は words と同じ並びの、bash が実際に渡す文字列 (scriptText)。
//
// 判定は出る順の並びで返す。入れ子 (sh -c、find -exec、fd -x) の中の判定を
// 先頭 1 つに絞ると、後ろにある HERDR_INPUT や、codex モードが GREP_R を
// 飛ばした後の判定が見えなくなる。
//
// gh api の判定は、語の並びと wrapper を剥がした結果の両方で、他の判定の後に足す。
// ここに置くと find -exec や fd -x が切り出した範囲にも、その中の env -S にも届く。
// find と fd 自身の語の並びは見ない。範囲の外にある find の条件 (`-name "$X"`) を
// gh api の引数として読んでしまうため。
func commandVerdict(words, scripts []string, infos []wordInfo, fed bool) []verdict {
	out := callVerdicts(words, scripts, infos, fed)
	args := stripWrappers(words)
	if len(args) > 0 && (args[0] == "find" || args[0] == "fd") {
		return out
	}
	out = append(out, piGhVerdicts(words, scripts, infos)...)
	if v := piGitVerdict(words, infos); v != "" {
		out = append(out, v)
	}
	if v := ghAPIVerdict(scripts, infos); v != "" {
		return append(out, v)
	}
	if v := ghAPIVerdict(alignScripts(words, scripts, args), alignInfos(words, infos, args)); v != "" {
		return append(out, v)
	}
	return out
}

func callVerdicts(words, scripts []string, infos []wordInfo, fed bool) []verdict {
	args, viaXargs, _ := unwrap(words)
	if len(args) == 0 {
		return nil
	}
	// xargs は -a が無ければ子の標準入力を /dev/null にする。
	fed = fed || viaXargs

	cmd := args[0]
	rest := args[1:]
	restScripts := alignScripts(words, scripts, rest)
	restInfos := alignInfos(words, infos, rest)

	// 文字列で受け取ったコマンドを解析し直して、同じ判定にかける。標準入力、
	// プロセス置換、コマンド置換から来るスクリプトは中身を読めない。
	if lang, ok := shellVariant(cmd); ok {
		i, hasC, fromStdin := shellScript(rest)
		switch {
		case fromStdin, i >= 0 && restInfos[i].subst:
			return []verdict{"SHELL_UNCHECKED"}
		case hasC && i >= 0:
			file, err := parseAs(restScripts[i], lang)
			if err != nil {
				return []verdict{"SHELL_C_UNPARSED"}
			}
			return scriptVerdicts(file, fed)
		}
		return nil
	}
	if (cmd == "source" || cmd == ".") && len(rest) > 0 && restInfos[0].subst {
		return []verdict{"SHELL_UNCHECKED"}
	}
	// nix-shell の --run と --command は、値の文字列を bash で実行する。
	if cmd == "nix-shell" {
		for i := 0; i+1 < len(rest); i++ {
			if rest[i] != "--run" && rest[i] != "--command" {
				continue
			}
			if restInfos[i+1].subst {
				return []verdict{"SHELL_UNCHECKED"}
			}
			file, err := parseAs(restScripts[i+1], syntax.LangBash)
			if err != nil {
				return []verdict{"SHELL_C_UNPARSED"}
			}
			return scriptVerdicts(file, fed)
		}
	}

	// 引数として受け取ったコマンドを同じ判定にかける。
	if cmd == "find" || cmd == "fd" {
		var subs []embedded
		deletes := false
		if cmd == "find" {
			subs, deletes = findActions(rest, restScripts, restInfos)
		} else {
			subs = fdCommands(rest, restScripts, restInfos)
		}
		var out []verdict
		// find -exec の子は find の標準入力を受け継ぎ、fd -x の子は /dev/null を読む。
		for _, sub := range subs {
			out = append(out, commandVerdict(sub.words, sub.scripts, sub.infos, fed || cmd == "fd")...)
		}
		if deletes {
			out = append(out, "FIND_DELETE")
		}
		return out
	}

	if cmd == "rg" && !fed && rgReadsStdin(rest, restInfos) {
		return []verdict{"RG_STDIN"}
	}
	if v := singleVerdict(cmd, rest); v != "" {
		return []verdict{v}
	}
	return nil
}

func singleVerdict(cmd string, rest []string) verdict {
	switch {
	case cmd == "herdr" && isHerdrInput(rest):
		return "HERDR_INPUT"
	case cmd == "rm":
		return "RM"
	case cmd == "eval":
		return "EVAL"
	case cmd == "shred":
		return "SHRED"
	case cmd == "pkill" && slices.ContainsFunc(optsBeforeDdash(rest), func(a string) bool {
		return a == "--full" || pkillFull.MatchString(a)
	}):
		return "PKILL_F"
	case cmd == "killall":
		return "KILLALL"
	case cmd == "kill" && killsEveryProcess(rest):
		return "KILL_ALL"
	case strings.HasPrefix(cmd, "mkfs."):
		return "MKFS"
	case cmd == "dd" && slices.ContainsFunc(rest, func(a string) bool { return strings.HasPrefix(a, "of=/dev/") }):
		return "DD_DEV"
	case cmd == "chmod":
		// --reference では数値モードの引数が存在しない。"777" はファイル名
		// (参照元か対象パス) である。
		if slices.ContainsFunc(optsBeforeDdash(rest), func(a string) bool { return isAbbrevOf(a, "--reference", 5) }) {
			return ""
		}
		if !slices.Contains(rest, "777") && !slices.Contains(rest, "0777") {
			return ""
		}
		if slices.ContainsFunc(optsBeforeDdash(rest), func(a string) bool {
			return chmodRecurs.MatchString(a) || isAbbrevOf(a, "--recursive", 5)
		}) {
			return "CHMOD_R_777"
		}
		if slices.Contains(rest, "/") {
			return "CHMOD_777_ROOT"
		}
		return ""
	case (cmd == "grep" || cmd == "egrep" || cmd == "fgrep") && grepRecursive(rest):
		return "GREP_R"
	case cmd == "git":
		return gitVerdict(rest)
	case runsNpmBiome(cmd, rest):
		return "NPM_BIOME"
	case installsOutsideNix(cmd, rest):
		return "GLOBAL_INSTALL"
	}
	return ""
}

// --- Nix の外へのインストール ---------------------------------------------

// ツールは Home Manager の宣言で入れる。プロジェクトの中に入れるもの
// (npm install、cargo add、uv add) は通す。

var (
	pipName    = regexp.MustCompile(`^pip[0-9.]*$`)
	pythonName = regexp.MustCompile(`^python[0-9.]*$`)
	// npm help install の aliases のうち、綴り違いを受け付ける isnt* を除いたもの。
	npmInstallAliases = []string{"install", "add", "i", "in", "ins", "inst", "insta", "instal"}
	// 別の語で値を取るグローバルオプション。
	// npm は任意の config を "--key value" で受け取るので数え上げきれない。ここに無い
	// ものがサブコマンドの前にあると通る。
	operandValueOpts = map[string][]string{
		"npm":   {"--location", "--prefix", "--userconfig", "--registry", "--loglevel", "--workspace", "-w"},
		"pnpm":  {"-C", "--dir", "--filter", "-F"},
		"pip":   {"--python", "--log", "--keyring-provider", "--proxy", "--retries", "--timeout", "--exists-action", "--trusted-host", "--cert", "--client-cert", "--cache-dir", "--use-feature", "--use-deprecated"},
		"cargo": {"--config", "-Z", "--color", "-C"},
		"go":    {"-C"},
		"mise":  {"-C", "--cd", "-E", "--env", "-j", "--jobs"},
	}
)

// cargo test install のように、サブコマンドより後ろの語は名前でもフィルタでもあり得る
// ので、サブコマンドの位置だけを見る。展開は空文字列として届き、分割されて消えることも
// あるので、サブコマンドとは読まない。
func firstOperand(cmd string, args []string) string {
	for i := 0; i < len(args); i++ {
		a := args[i]
		switch {
		case slices.Contains(operandValueOpts[cmd], a):
			i++
		case a == "" || strings.HasPrefix(a, "-") || strings.HasPrefix(a, "+"):
		default:
			return a
		}
	}
	return ""
}

func hasPair(args []string, a string, b ...string) bool {
	for i := 0; i+1 < len(args); i++ {
		if args[i] == a && slices.Contains(b, args[i+1]) {
			return true
		}
	}
	return false
}

// npm は global と location をそれぞれ後勝ちで読み、global || location === "global"
// で global モードになる (@npmcli/config の definitions.js の flatten)。
func npmGlobal(args []string) bool {
	global, location := false, ""
	for i, a := range args {
		switch {
		case a == "-g" || a == "--global" || a == "--global=true":
			global = true
		case a == "--global=false" || a == "--no-global":
			global = false
		case strings.HasPrefix(a, "--location="):
			location = a[len("--location="):]
		case a == "--location" && i+1 < len(args):
			location = args[i+1]
		}
	}
	return global || location == "global"
}

// bun、deno、mise の -g は短いオプションの束にも入る (deno install -gA)。値を付属
// させた束 (-estaging) にも一致するが、取りこぼすより過剰に一致させる側へ倒す。
func hasGlobalFlag(args []string) bool {
	return slices.ContainsFunc(args, func(a string) bool {
		return a == "--global" || len(a) > 1 && a[0] == '-' && a[1] != '-' && strings.Contains(a, "g")
	})
}

// 先頭の語だけがシグナルの指定になり (-9、-KILL、-s KILL、-n 9)、残りは pid。
// pid の -1 は、シグナルを送れるすべてのプロセスを指す。シェルは -01 も -1 と読む。
func killsEveryProcess(args []string) bool {
	if len(args) > 0 && args[0] != "--" && strings.HasPrefix(args[0], "-") {
		if args[0] == "-s" || args[0] == "-n" {
			args = drop(args, 2)
		} else {
			args = args[1:]
		}
	}
	return slices.ContainsFunc(args, func(a string) bool {
		pid, err := strconv.Atoi(a)
		return err == nil && pid == -1
	})
}

func installsOutsideNix(cmd string, rest []string) bool {
	args := optsBeforeDdash(rest)
	switch {
	case cmd == "brew":
		// instal は brew が install の別名にしている (Homebrew の commands.rb)。
		return slices.Contains([]string{"install", "instal"}, firstOperand(cmd, args))
	case cmd == "bun":
		return slices.Contains([]string{"add", "a", "install", "i"}, firstOperand(cmd, args)) && hasGlobalFlag(args)
	case cmd == "deno":
		return slices.Contains([]string{"install", "i"}, firstOperand(cmd, args)) && hasGlobalFlag(args)
	case cmd == "mise":
		return slices.Contains([]string{"use", "u"}, firstOperand(cmd, args)) && hasGlobalFlag(args)
	case cmd == "npm":
		return slices.Contains(npmInstallAliases, firstOperand(cmd, args)) && npmGlobal(args)
	case cmd == "pnpm":
		return slices.Contains([]string{"add", "install", "i"}, firstOperand(cmd, args)) && npmGlobal(args)
	case cmd == "yarn":
		return hasPair(args, "global", "add")
	case pipName.MatchString(cmd):
		return firstOperand("pip", args) == "install"
	case cmd == "pipx":
		return firstOperand(cmd, args) == "install"
	case pythonName.MatchString(cmd):
		// -m の後ろはモジュールの引数で、-c の後ろはスクリプトの引数。
		for i, a := range args {
			switch {
			case a == "-c":
				return false
			case a == "-m" && i+1 < len(args) && pipName.MatchString(args[i+1]):
				return firstOperand("pip", args[i+2:]) == "install"
			case strings.HasPrefix(a, "-m") && pipName.MatchString(a[2:]):
				return firstOperand("pip", args[i+1:]) == "install"
			}
		}
		return false
	case cmd == "uv":
		return hasPair(args, "pip", "install") || hasPair(args, "tool", "install")
	case cmd == "cargo":
		return slices.Contains([]string{"install", "binstall"}, firstOperand(cmd, args))
	case cmd == "go":
		return firstOperand(cmd, args) == "install"
	case cmd == "gem":
		// gem は曖昧でない限りコマンドの省略を受け付け、gem i は install になる。
		return isAbbrevOf(firstOperand(cmd, args), "install", 1)
	case cmd == "nix":
		return hasPair(args, "profile", "install", "add")
	case cmd == "nix-env":
		// 操作は先頭の文字で決まる (-iA は --install --attr)。-I は include path。
		return slices.ContainsFunc(args, func(a string) bool {
			return a == "--install" || len(a) > 1 && a[0] == '-' && a[1] == 'i'
		})
	}
	return false
}

// --- AST 全体の走査 -------------------------------------------------------

// zsh の glob 修飾子のうち、e と + は修飾子の中に書いたコードを実行する。e の
// 区切り文字は英数字でもよく (`f(eXcodeX)`)、+ の後ろの関数名は数字で始まって
// もよい (`f(+123)`)。他の修飾子の引数と見分けるには修飾子列を zsh と同じに
// 読む必要があるので、括弧の中に e か + があれば実行とみなす。`u:joe:` や
// `L+10` のような別の修飾子にも一致するが、取りこぼすより過剰に一致させる側へ
// 倒す。
//
// 修飾子になるのは語の途中から始まる括弧と `(#q...)` で、語の先頭から始まる
// 括弧 (foreach の一覧など) は glob のグループになる。bash として解析すると
// `*(...)` は ExtGlob になり、zsh として解析すると括弧ごと Lit に入る。
var globExecQualifier = regexp.MustCompile(`[^(\s]\([^()]*(e|\+)|\(#q[^()]*(e|\+)`)

func runsGlobQualifier(word *syntax.Word) bool {
	var b strings.Builder
	for _, part := range word.Parts {
		switch part := part.(type) {
		case *syntax.Lit:
			// エスケープした文字は修飾子の構文にならないので、括弧も e も消す。
			escaped := false
			for _, r := range part.Value {
				switch {
				case escaped:
					b.WriteByte('_')
					escaped = false
				case r == '\\':
					escaped = true
				default:
					b.WriteRune(r)
				}
			}
		case *syntax.ExtGlob:
			b.WriteString(part.Op.String() + part.Pattern.Value + ")")
		default:
			// 展開や引用の直後の括弧も修飾子になるので、括弧の前の文字として残す。
			b.WriteString("_")
		}
	}
	return globExecQualifier.MatchString(b.String())
}

var (
	gitIdentityVar    = regexp.MustCompile(`^GIT_(AUTHOR|COMMITTER)_(NAME|EMAIL)$`)
	gitIdentityAssign = regexp.MustCompile(`^GIT_(AUTHOR|COMMITTER)_(NAME|EMAIL)=`)
)

// 判定を出る順に返す。採用するのは先頭 1 つだけだが、順序は
// testdata/verdict-precedence-cases.txt が固定している契約なので、途中で
// 打ち切らずに並びとして組み立てる。
//
// fed は file 全体が標準入力を与えられているか (sh -c の外側の状態)。
func analyze(file *syntax.File, fed bool) []verdict {
	var verdicts []verdict
	type call struct {
		node           *syntax.CallExpr
		words, scripts []string
		infos          []wordInfo
	}
	var calls []call
	// heredoc の本文はファイル名展開を受けないので、glob 修飾子として読まない。
	// Walk は Redirect を本文の Word より先に訪問する。
	heredocs := map[*syntax.Word]bool{}
	// 標準入力を与えられた部分木の中の呼び出し。$( ) の中も含めるので、文に
	// 付いた `<` を受け継がない $( ) の中の rg は取りこぼす。
	fedCalls := map[*syntax.CallExpr]bool{}
	// 標準入力にヒアドキュメントかヒアストリングを受ける呼び出しと、その語。
	stdinWords := map[*syntax.CallExpr]*syntax.Word{}
	feed := func(node syntax.Node) {
		syntax.Walk(node, func(node syntax.Node) bool {
			if call, ok := node.(*syntax.CallExpr); ok {
				fedCalls[call] = true
			}
			return true
		})
	}

	syntax.Walk(file, func(node syntax.Node) bool {
		// GIT_AUTHOR_* / GIT_COMMITTER_* は config を触らずに identity を変える。
		// 代入の前置でも export でも Assign になる。for の変数と関数名も同じ
		// 名前の欄を持つので、取りこぼさないよう同じく見る。
		var name *syntax.Lit
		switch node := node.(type) {
		case *syntax.Assign:
			name = node.Name
		case *syntax.WordIter:
			name = node.Name
		case *syntax.FuncDecl:
			name = node.Name
		case *syntax.Stmt:
			if feedsStdin(node) {
				feed(node)
			}
			if call, ok := node.Cmd.(*syntax.CallExpr); ok {
				if word := stdinDocument(node); word != nil {
					stdinWords[call] = word
				}
			}
		case *syntax.BinaryCmd:
			if node.Op == syntax.Pipe || node.Op == syntax.PipeAll {
				feed(node.Y)
			}
		case *syntax.Redirect:
			if node.Hdoc != nil {
				heredocs[node.Hdoc] = true
			}
		case *syntax.Word:
			if !heredocs[node] && runsGlobQualifier(node) {
				verdicts = append(verdicts, "GLOB_EXEC")
			}
		case *syntax.CallExpr:
			c := call{node, make([]string, len(node.Args)), make([]string, len(node.Args)), readWordInfos(node.Args)}
			for i, word := range node.Args {
				c.words[i] = wordText(word)
				c.scripts[i] = scriptText(word)
			}
			calls = append(calls, c)
		}
		if name != nil && gitIdentityVar.MatchString(name.Value) {
			verdicts = append(verdicts, "GIT_IDENTITY")
		}
		return true
	})

	// env 経由なら素の語として届く。
	for _, c := range calls {
		for _, word := range c.words {
			if gitIdentityAssign.MatchString(word) {
				verdicts = append(verdicts, "GIT_IDENTITY")
			}
		}
	}

	for _, c := range calls {
		if v, ok := documentVerdicts(c.words, stdinWords[c.node]); ok {
			verdicts = append(verdicts, v...)
			continue
		}
		verdicts = append(verdicts, commandVerdict(c.words, c.scripts, c.infos, fed || fedCalls[c.node])...)
	}

	return verdicts
}

// 標準入力へつないだヒアドキュメントかヒアストリングの語。無ければ nil。
func stdinDocument(stmt *syntax.Stmt) *syntax.Word {
	var word *syntax.Word
	for _, r := range stmt.Redirs {
		if r.N != nil && r.N.Value != "0" {
			continue
		}
		switch r.Op {
		case syntax.Hdoc, syntax.DashHdoc:
			word = r.Hdoc
		case syntax.WordHdoc:
			word = r.Word
		case syntax.RdrIn, syntax.RdrInOut, syntax.DplIn:
			// 後ろのリダイレクトが標準入力を置き換える。
			word = nil
		}
	}
	return word
}

// シェルがスクリプトを標準入力のヒアドキュメントから読むなら、その中身を同じ判定に
// かける。中身はコマンドの中に書かれているので読める。中のコマンドはシェルの
// 標準入力 (ヒアドキュメントの残り) を受け継ぐ。ok はこの経路で判定したか。
func documentVerdicts(words []string, doc *syntax.Word) (_ []verdict, ok bool) {
	if doc == nil {
		return nil, false
	}
	args := stripWrappers(words)
	if len(args) == 0 {
		return nil, false
	}
	lang, isShell := shellVariant(args[0])
	if !isShell {
		return nil, false
	}
	if _, _, fromStdin := shellScript(args[1:]); !fromStdin {
		return nil, false
	}
	// 引用しない区切りのヒアドキュメントは中のコマンド置換を展開してから渡す。
	if readWordInfo(doc).subst {
		return []verdict{"SHELL_UNCHECKED"}, true
	}
	file, err := parseAs(scriptText(doc), lang)
	if err != nil {
		return []verdict{"SHELL_C_UNPARSED"}, true
	}
	return scriptVerdicts(file, true), true
}

// ghAPIDecide は外側の構文木しか歩かないので、文字列から解析し直したスクリプトの
// gh api は Pi 向けにここで拾う。読み取りでも、外側の `sh -c 'gh api …'` を
// 間接呼び出しとして止めるのと揃えて止める。
func scriptVerdicts(file *syntax.File, fed bool) []verdict {
	verdicts := analyze(file, fed)
	if _, ok := ghAPIDecide(file, true); ok {
		verdicts = append(verdicts, "GH_API_SCRIPT")
	}
	return verdicts
}

// 非対話シェルは & で起動したコマンドの標準入力を /dev/null にする。
func feedsStdin(stmt *syntax.Stmt) bool {
	if stmt.Background {
		return true
	}
	return slices.ContainsFunc(stmt.Redirs, func(r *syntax.Redirect) bool {
		if r.N != nil && r.N.Value != "0" {
			return false
		}
		switch r.Op {
		case syntax.RdrIn, syntax.RdrInOut, syntax.DplIn, syntax.Hdoc, syntax.DashHdoc, syntax.WordHdoc:
			return true
		}
		return false
	})
}

// agent-guard は Claude Code と Codex の PreToolUse フックで、Pi の拡張からも呼ぶ。
// stdin で hook payload を受け取り、ブロックするなら理由を stderr に出して exit 2 で
// 終わる。
//
//	agent-guard banned         Claude Code の Bash と Monitor 用。Herdr 入力ガードと禁止コマンド。gh api の書き込みは確認に回す
//	agent-guard codex          Codex の Bash と apply_patch 用。Bash は Herdr 入力ガードと禁止コマンド、apply_patch は Home Manager の管理下を守る
//	agent-guard pi             Pi の Bash 用。禁止コマンドと、remote を変える gh と git のコマンドを止める
//	agent-guard managed-paths  Claude Code の Edit/Write 用。Home Manager の管理下を守る
//
// 判定に届かなかった失敗はすべて exit 2 にする。Claude Code と Codex は exit 2 だけを
// ブロックとして扱い、それ以外の失敗ではコマンドを通してしまう。
package main

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/signal"
	"slices"
	"strings"
	"syscall"

	"mvdan.cc/sh/v3/fileutil"
	"mvdan.cc/sh/v3/syntax"

	"agent-hooks/agent-guard/rules"
)

const parseFailure = "banned-commands hook could not parse this command as bash (syntax error); refusing to run it unchecked. Fix the command and retry."

func block(message string) {
	fmt.Fprintln(os.Stderr, message)
	os.Exit(2)
}

func refuse(format string, args ...any) {
	block(fmt.Sprintf("agent-guard "+format+"; refusing to run the command unchecked.", args...))
}

// codexSkipped は Codex では使わない判定。
var codexSkipped = []verdict{"GH_API_WRITE", "GH_WRITE", "GIT_PUSH"}

// bannedSkipped は Claude Code では使わない判定。gh api の書き込みは止めずに
// needsApproval が確認にする。GIT_OUTPUT は Codex のサンドボックスを
// 守る判定で、Claude Code の書き込みは権限設定が見る。
var bannedSkipped = []verdict{"GH_API_WRITE", "GH_API_METHOD", "GH_API_GET", "GIT_OUTPUT", "GH_WRITE", "GIT_PUSH"}

// piSkipped は Pi では使わない判定。Pi の Bash はリダイレクトでも書き込み先を
// 確かめずに書けるので、GIT_OUTPUT は守りにならない。
var piSkipped = []verdict{"GH_API_WRITE", "GIT_OUTPUT"}

type toolCall struct {
	name    string // 文字列の tool_name がなければ空
	cwd     string // 文字列の cwd がなければ空
	value   string
	present bool
}

// readToolInput は payload 全体を読んでから解析する。json.Decoder は最初の値で
// 止まるので、`{...}` の後ろに NUL や別の値が続く payload を黙って受け入れて
// しまう。
func readToolInput(r io.Reader, field string) (toolCall, error) {
	data, err := io.ReadAll(r)
	if err != nil {
		return toolCall{}, fmt.Errorf("could not read the payload from stdin: %w", err)
	}
	var payload struct {
		ToolName  json.RawMessage            `json:"tool_name"`
		Cwd       json.RawMessage            `json:"cwd"`
		ToolInput map[string]json.RawMessage `json:"tool_input"`
	}
	if err := json.Unmarshal(data, &payload); err != nil {
		return toolCall{}, fmt.Errorf("received a malformed payload: %w", err)
	}
	var call toolCall
	// tool_name を見るのは codex モードだけなので、文字列でなくてもここでは
	// 失敗にせず、空のまま返す。
	_ = json.Unmarshal(payload.ToolName, &call.name)
	_ = json.Unmarshal(payload.Cwd, &call.cwd)
	raw, ok := payload.ToolInput[field]
	if !ok || string(raw) == "null" {
		return call, nil
	}
	if err := json.Unmarshal(raw, &call.value); err != nil {
		return toolCall{}, fmt.Errorf("received a non-string tool_input.%s", field)
	}
	call.present = true
	return call, nil
}

// parse は shfmt が stdin を読むときと同じ方言を選ぶ。先頭の shebang が分かる
// 方言ならそれを、そうでなければ bash を使う。
func parse(command string) (*syntax.File, error) {
	lang := syntax.LangBash
	if err := lang.Set(fileutil.Shebang([]byte(command))); err != nil || lang == syntax.LangAuto {
		lang = syntax.LangBash
	}
	return parseAs(command, lang)
}

func parseAs(command string, lang syntax.LangVariant) (*syntax.File, error) {
	parser := syntax.NewParser(syntax.KeepComments(true), syntax.Variant(lang))
	return parser.Parse(strings.NewReader(command+"\n"), "")
}

// checkBanned はブロックするならその理由を、通すなら "" を返す。skip に挙げた
// 判定は飛ばし、残りの先頭を使う。
func checkBanned(command string, ruleSet []rules.Rule, skip ...verdict) string {
	return bannedMessage(command, parseOrNil(command), ruleSet, skip)
}

func parseOrNil(command string) *syntax.File {
	file, err := parse(command)
	if err != nil {
		return nil
	}
	return file
}

// bannedMessage は解析に失敗した command を file == nil で受ける。
func bannedMessage(command string, file *syntax.File, ruleSet []rules.Rule, skip []verdict) string {
	var verdicts []verdict
	if file != nil {
		verdicts = analyze(file, false)
	}
	if herdrInputCommand(command, verdicts) {
		return herdrInputMessage
	}
	if message, ok := rules.Match(command, ruleSet); ok {
		return message
	}
	if file == nil {
		return parseFailure
	}
	for _, v := range verdicts {
		if !slices.Contains(skip, v) {
			return verdictMessages[v]
		}
	}
	return ""
}

func checkCommand(command string, present bool, skip ...verdict) {
	if !present {
		refuse("received no tool_input.command string")
	}
	ruleSet, err := rules.Load()
	if err != nil {
		refuse("cannot load its rules (%v)", err)
	}
	if message := checkBanned(command, ruleSet, skip...); message != "" {
		block(message)
	}
}

func needsApproval(command string) bool {
	file := parseOrNil(command)
	return file != nil && slices.Contains(analyze(file, false), "GH_API_WRITE")
}

func ask(reason string) {
	err := json.NewEncoder(os.Stdout).Encode(map[string]any{
		"hookSpecificOutput": map[string]string{
			"hookEventName":            "PreToolUse",
			"permissionDecision":       "ask",
			"permissionDecisionReason": reason,
		},
	})
	if err != nil {
		refuse("could not ask for approval (%v)", err)
	}
}

// 端末が stdin なら Claude Code からの呼び出しではない。読むとハングする。
func stdinIsTerminal() bool {
	info, err := os.Stdin.Stat()
	return err == nil && info.Mode()&os.ModeCharDevice != 0
}

func run(mode string) {
	if stdinIsTerminal() {
		refuse("stdin is a terminal, not a piped payload")
	}

	field := "command"
	if mode == "managed-paths" {
		field = "file_path"
	}
	call, err := readToolInput(os.Stdin, field)
	if err != nil {
		refuse("%v", err)
	}
	value, present := call.value, call.present

	switch mode {
	case "managed-paths":
		// Write/Edit 以外 (NotebookEdit など) は file_path を持たない。
		if present && value != "" && isManaged(value) {
			block(managedMessage)
		}
	case "codex":
		// matcher を広げたときに想定外のツールを誤って判定しないよう、ここでも
		// tool_name を見る。
		if call.name == "" {
			refuse("received no tool_name string")
		}
		if call.name == "apply_patch" {
			if !present {
				refuse("received no tool_input.command patch")
			}
			if patchTouchesManaged(call.cwd, value) {
				block(managedMessage)
			}
			return
		}
		if call.name != "Bash" {
			return
		}
		checkCommand(value, present, codexSkipped...)
	case "banned":
		// ws だけを渡した Monitor は command を持たない。
		if call.name == "Monitor" && !present {
			return
		}
		checkCommand(value, present, bannedSkipped...)
		if needsApproval(value) {
			ask(verdictMessages["GH_API_WRITE"])
		}
	case "pi":
		checkCommand(value, present, piSkipped...)
	}
}

// guard は body の想定外の panic も、判定に届かなかった失敗として終える。
func guard(body func()) {
	defer func() {
		if r := recover(); r != nil {
			refuse("failed before reaching a verdict (%v)", r)
		}
	}()
	body()
}

func main() {
	modes := []string{"banned", "codex", "pi", "managed-paths"}
	if len(os.Args) != 2 || !slices.Contains(modes, os.Args[1]) {
		refuse("usage: agent-guard {banned|codex|pi|managed-paths}")
	}
	mode := os.Args[1]

	// シグナルで終わると 128+n になり、ブロックと見なされない。読み取りの途中で
	// 止まっていても、受けた時点で拒否する。
	signals := make(chan os.Signal, 1)
	signal.Notify(signals, syscall.SIGHUP, syscall.SIGINT, syscall.SIGTERM, syscall.SIGPIPE)
	go func() {
		sig := <-signals
		refuse("received %v before reaching a verdict", sig)
	}()

	guard(func() { run(mode) })
}

package main

// 既存ケースのコマンドを全モードに流した判定を golden ファイルと突き合わせる。
// ケースごとの期待値を持たない行も含め、モード間で判定が動いたことを検出する。
// 意図して判定を変えたときは go test -run TestVerdictGolden -update-golden で書き直す。

import (
	"bytes"
	"encoding/json"
	"flag"
	"os"
	"slices"
	"strings"
	"testing"
)

const goldenFile = "testdata/golden-verdicts.jsonl"

var updateGolden = flag.Bool("update-golden", false, "rewrite "+goldenFile)

type goldenVerdicts struct {
	Command string `json:"command"`
	Banned  string `json:"banned"`
	Codex   string `json:"codex"`
	Pi      string `json:"pi"`
	GhAPI   string `json:"gh_api"`
}

func goldenCommands(t *testing.T) []string {
	t.Helper()
	var commands []string
	for _, name := range []string{"testdata/banned-cases.json", "testdata/codex-cases.pkl"} {
		for _, c := range loadCaseFile(t, name) {
			commands = append(commands, c.Command)
		}
	}
	data, err := os.ReadFile("testdata/verdict-precedence-cases.txt")
	if err != nil {
		t.Fatal(err)
	}
	for line := range strings.SplitSeq(string(data), "\n") {
		if line != "" && !strings.HasPrefix(line, "#") {
			_, command, _ := strings.Cut(line, "\t")
			commands = append(commands, command)
		}
	}
	for _, c := range ghAPICases {
		commands = append(commands, c.command)
	}
	slices.Sort(commands)
	return slices.Compact(commands)
}

func bannedLabel(message string) string {
	switch message {
	case "":
		return "pass"
	case parseFailure:
		return "parse-failure"
	case herdrInputMessage:
		return "herdr-input"
	}
	for v, m := range verdictMessages {
		if m == message {
			return string(v)
		}
	}
	return "rule: " + message
}

func goldenFor(t *testing.T, command string) goldenVerdicts {
	t.Helper()
	ruleSet := loadRules(t)
	g := goldenVerdicts{
		Command: command,
		Banned:  bannedLabel(checkBanned(command, ruleSet, bannedSkipped...)),
		Codex:   bannedLabel(checkBanned(command, ruleSet, codexSkipped...)),
		Pi:      bannedLabel(checkBanned(command, ruleSet, piSkipped...)),
		GhAPI:   "none",
	}
	if g.Pi == "pass" {
		if decision, ok := ghAPIDecide(parseOrNil(command), true); ok && decision.decision != "allow" {
			g.Pi = "block: " + decision.decision + ": " + decision.reason
		}
	}
	if decision, ok := checkGhAPI(command); ok {
		g.GhAPI = decision.decision + ": " + decision.reason
	}
	return g
}

func TestVerdictGolden(t *testing.T) {
	var got bytes.Buffer
	encoder := json.NewEncoder(&got)
	encoder.SetEscapeHTML(false)
	for _, command := range goldenCommands(t) {
		if err := encoder.Encode(goldenFor(t, command)); err != nil {
			t.Fatal(err)
		}
	}
	if *updateGolden {
		if err := os.WriteFile(goldenFile, got.Bytes(), 0o644); err != nil {
			t.Fatal(err)
		}
		return
	}
	want, err := os.ReadFile(goldenFile)
	if err != nil {
		t.Fatal(err)
	}
	if string(want) == got.String() {
		return
	}
	wantLines, gotLines := strings.Split(string(want), "\n"), strings.Split(got.String(), "\n")
	i := 0
	for i < min(len(wantLines), len(gotLines)) && wantLines[i] == gotLines[i] {
		i++
	}
	t.Fatalf("%s differs at line %d (rerun with -update-golden if intended)\nwant: %s\ngot:  %s", goldenFile, i+1, at(wantLines, i), at(gotLines, i))
}

func at(lines []string, i int) string {
	if i < len(lines) {
		return lines[i]
	}
	return "(end of file)"
}

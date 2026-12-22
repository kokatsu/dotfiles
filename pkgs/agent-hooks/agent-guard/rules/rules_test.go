package rules

import (
	"regexp"
	"slices"
	"testing"
)

// 集合が狭まると禁止コマンドを取りこぼすので、期待値は定数から作らず書き下す。
func TestSpaceClasses(t *testing.T) {
	space := []rune{
		'\t', '\n', '\v', '\f', '\r', ' ', 0xa0, 0x1680,
		0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2007, 0x2008, 0x2009, 0x200a,
		0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff,
	}
	jqSpace := slices.Sorted(slices.Values(append([]rune{0x85}, space...)))
	for class, want := range map[string][]rune{SpaceClass: space, JQSpaceClass: jqSpace} {
		re := regexp.MustCompile(`^[` + class + `]$`)
		var got []rune
		for cp := rune(1); cp <= 0xffff; cp++ {
			if (cp < 0xd800 || cp > 0xdfff) && re.MatchString(string(cp)) {
				got = append(got, cp)
			}
		}
		if !slices.Equal(got, want) {
			t.Errorf("[%s] matches %U, want %U", class, got, want)
		}
	}
}

func TestConvert(t *testing.T) {
	cases := map[string]string{
		"a[[:space:]]+b":    "a[" + SpaceClass + "]+b",
		"([^[:alnum:]_]|$)": "([^A-Za-z0-9_]|$)",
		"[[:alnum:]]":       "[A-Za-z0-9]",
	}
	for in, want := range cases {
		if got := Convert(in); got != want {
			t.Errorf("Convert(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestEveryRuleConverts(t *testing.T) {
	ruleSet, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	posixClass := regexp.MustCompile(`\[:[a-z]+:\]`)
	for _, rule := range ruleSet {
		if converted := Convert(rule.Pattern); posixClass.MatchString(converted) {
			t.Errorf("POSIX class survived conversion: %s", converted)
		}
	}
}

// 許可する POSIX クラスを 2 つに限るのは、Convert が知っているのがこの 2 つ
// だけだからである。3 つ目を JSON へ足すと、Go の ASCII だけの同名クラスとして
// 黙って解釈され、locale の集合より狭くなる。
func TestRulesUseOnlyKnownClasses(t *testing.T) {
	ruleSet, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	known := map[string]bool{"[:space:]": true, "[:alnum:]": true}
	posixClass := regexp.MustCompile(`\[:[a-z]+:\]`)
	for _, rule := range ruleSet {
		for _, found := range posixClass.FindAllString(rule.Pattern, -1) {
			if !known[found] {
				t.Errorf("unknown POSIX class %s in: %s", found, rule.Pattern)
			}
		}
	}
}

// Go の \s は ASCII の空白にしか一致せず、SpaceClass より狭い。
func TestRulesAvoidASCIISpace(t *testing.T) {
	ruleSet, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	for _, rule := range ruleSet {
		if regexp.MustCompile(`\\[sS]`).MatchString(rule.Pattern) {
			t.Errorf(`use [[:space:]] or [^[:space:]] instead of \s or \S in: %s`, rule.Pattern)
		}
	}
}

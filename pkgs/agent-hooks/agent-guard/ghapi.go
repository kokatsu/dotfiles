package main

// gh api の判定。
//
// ghAPIVerdict は Codex と Pi 用。config/codex/rules/managed.rules は `gh api -X GET` で
// 始まる呼び出しを確認なしにサンドボックスの外で走らせるので、その後ろでメソッドや
// 送信先を変えさせない。Pi には確認の仕組みがないので、GET 以外も止める。
//
// ghAPINeedsApproval は Claude Code 用。書き込みかファイルの送信になりうる呼び出しを確認に回す。

import (
	"regexp"
	"strings"

	"mvdan.cc/sh/v3/syntax"
)

// gh api の短オプションで値を取る文字。真偽値を入れると `-iF a=b` の F が i に食われる。
const ghAPIShortValue = "FHXqpft"

var ghAPILongValue = map[string]bool{
	"cache": true, "field": true, "header": true, "hostname": true, "input": true,
	"jq": true, "method": true, "preview": true, "raw-field": true, "template": true,
}

// 語の文字列 (wordText) だけでは分からない、展開についての情報。
type wordInfo struct {
	literal    bool   // 展開もグロブも含まない
	splittable bool   // 語分割かグロブで別の語を増やしうる
	list       bool   // "$@" や "${a[@]}" のように、位置によらず複数の語になる展開を含む
	prefix     string // 最初の展開かグロブより前の、bash が渡す字面
	text       string // 展開を空文字にした全体 (scriptText)
	unsure     bool   // env -S が展開を含む文字列を分割して作った語
	subst      bool   // コマンド置換かプロセス置換を含む
}

func expandsToList(exp *syntax.ParamExp) bool {
	if exp.Length {
		return false
	}
	if index, ok := exp.Index.(*syntax.Word); ok {
		lit := index.Lit()
		return lit == "@" || lit == "*"
	}
	return exp.Param != nil && (exp.Param.Value == "@" || exp.Param.Value == "*")
}

func readWordInfo(word *syntax.Word) wordInfo {
	info := wordInfo{literal: true, text: scriptText(word)}
	add := func(s string) {
		if info.literal {
			info.prefix += s
		}
	}
	expand := func(splits bool) {
		info.literal = false
		info.splittable = info.splittable || splits
	}
	unquoted := func(s string) string { return unescape(s, func(byte) bool { return true }) }
	for _, part := range word.Parts {
		switch part := part.(type) {
		case *syntax.Lit:
			// 引用の外の glob とブレース展開は、ファイル名や複数の語に置き換わる。
			if at := expansionAt(part.Value); at >= 0 {
				add(unquoted(part.Value[:at]))
				expand(true)
				continue
			}
			add(unquoted(part.Value))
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
					info.list = info.list || expandsToList(inner)
					// "$@" と添字つきは引用の中でも複数語に増える。
					expand(inner.Param != nil && (inner.Param.Value == "@" || inner.Param.Value == "*") || inner.Index != nil)
				case *syntax.CmdSubst:
					info.subst = true
					expand(true)
				default:
					expand(true)
				}
			}
		case *syntax.ParamExp:
			info.list = info.list || expandsToList(part)
			expand(true)
		case *syntax.CmdSubst, *syntax.ProcSubst:
			info.subst = true
			expand(true)
		default:
			expand(true)
		}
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
// 情報を引き継ぐ。env -S の分割で作られた語は元の語と一致しない。それらは字面として
// 扱い、元の語に展開があるか、自身が $ を含むなら unsure にする。env -S は自分でも
// ${VAR} を展開するため。
func alignInfos(words []string, infos []wordInfo, rest []string) []wordInfo {
	allLiteral := true
	for _, info := range infos {
		allLiteral = allLiteral && info.literal
	}
	out := make([]wordInfo, len(rest))
	for i, arg := range rest {
		if k := len(words) - len(rest) + i; k >= 0 && (words[k] == arg || commandName(words[k]) == arg) {
			out[i] = infos[k]
			continue
		}
		out[i] = wordInfo{literal: true, prefix: arg, text: arg, unsure: !allLiteral || strings.Contains(arg, "$")}
	}
	return out
}

type ghAPIOption struct {
	name  string // 長いオプションの名前か、束の中で最初に値を取る文字。無ければ空
	value string
	glued bool // 値が同じ語に付いている
}

func parseGhAPIOption(text string) ghAPIOption {
	if long, ok := strings.CutPrefix(text, "--"); ok {
		name, value, glued := strings.Cut(long, "=")
		return ghAPIOption{name, value, glued}
	}
	if i := strings.IndexAny(text, ghAPIShortValue); i >= 0 {
		return ghAPIOption{text[i : i+1], text[i+1:], i+1 < len(text)}
	}
	return ghAPIOption{}
}

// last は最後に読んだ語の位置、readable は展開がオプションの名前を隠していないか。
func ghAPIOptionAt(args []wordInfo, i int) (name string, value wordInfo, last int, readable bool) {
	arg := args[i]
	opt := parseGhAPIOption(arg.prefix)
	takesValue := len(opt.name) == 1 || ghAPILongValue[opt.name]
	readable = arg.literal || takesValue && opt.glued
	switch {
	case !takesValue:
		return opt.name, wordInfo{}, i, readable
	case opt.glued:
		value = arg
		value.prefix = opt.value
		value.text = strings.TrimPrefix(arg.text, strings.TrimSuffix(arg.prefix, opt.value))
	case i+1 < len(args):
		i++
		value = args[i]
	}
	return opt.name, value, i, readable
}

// args は api の後ろの語。メソッドの値の読める指定がちょうど 1 つあり、それが GET なら
// github.com の読み取りに留まることを確かめる。展開は、オプションを持ち込めない位置に
// 限って認める。
func ghAPIVerdict(args []wordInfo) (method string, v verdict) {
	widens, unreadable, endOfOptions := false, false, false
	var methods []string
	for i := 0; i < len(args) && !unreadable; i++ {
		arg := args[i]
		opaque := !arg.literal && arg.prefix == ""
		if arg.unsure || !endOfOptions && (arg.splittable || opaque) {
			unreadable = true
			break
		}
		if endOfOptions || !strings.HasPrefix(arg.prefix, "-") {
			lower := strings.ToLower(arg.prefix)
			widens = widens || opaque || strings.HasPrefix(lower, "http://") || strings.HasPrefix(lower, "https://")
			continue
		}
		if arg.literal && arg.prefix == "--" {
			endOfOptions = true
			continue
		}
		name, value, last, readable := ghAPIOptionAt(args, i)
		i = last
		unreadable = unreadable || !readable || value.splittable || value.unsure
		switch name {
		case "X", "method":
			unreadable = unreadable || !value.literal || value.prefix == ""
			methods = append(methods, strings.ToUpper(value.prefix))
		case "F", "field", "input":
			widens = true
		case "hostname":
			widens = widens || !value.literal || value.prefix != "github.com"
		}
	}
	switch {
	case unreadable || len(methods) != 1:
		return "", "GH_API_METHOD"
	case methods[0] == "GET" && widens:
		return "GET", "GH_API_GET"
	}
	return methods[0], ""
}

var (
	graphqlRead     = regexp.MustCompile(`^\s*(query\b|\{)`)
	graphqlMutation = regexp.MustCompile(`\bmutation\b`)
)

// args は api の後ろの語。メソッドを省いた gh api は、フィールドがあれば POST になる。
// GraphQL は読み取りも POST なので、メソッドではなくクエリを見る。
//
// "${a[@]}" のような列の展開を除き、展開は書かれた位置の役割どおりに読み、
// 値が "@path" や別のオプションに化けることまでは疑わない。疑うと "$R/pulls/1" や
// -F n="$n" のような普通の読み取りが確認になる。
func ghAPINeedsApproval(args []wordInfo) bool {
	method, endpoint := "", ""
	hasFields, readQuery, unreadQuery, endOfOptions := false, false, false, false
	for i := 0; i < len(args); i++ {
		arg := args[i]
		if arg.unsure || arg.list {
			return true
		}
		if endOfOptions || !strings.HasPrefix(arg.prefix, "-") {
			// $ARGS はオプションの並びでありうる。/ を含む語はエンドポイントとみなす。
			if arg.splittable && arg.prefix == "" && !strings.Contains(arg.text, "/") {
				return true
			}
			endpoint = arg.text
			continue
		}
		if arg.literal && arg.prefix == "--" {
			endOfOptions = true
			continue
		}
		name, value, last, readable := ghAPIOptionAt(args, i)
		i = last
		if !readable || value.unsure || value.list {
			return true
		}
		// 短オプションの値は -X=GET とも書ける。
		if len(name) == 1 {
			value.prefix = strings.TrimPrefix(value.prefix, "=")
			value.text = strings.TrimPrefix(value.text, "=")
		}
		switch name {
		case "X", "method":
			if !value.literal {
				return true
			}
			method = strings.ToUpper(value.prefix)
		case "input":
			return true
		case "f", "raw-field", "F", "field":
			hasFields = true
			key, content, keyReadable := strings.Cut(value.prefix, "=")
			if typed := name == "F" || name == "field"; typed && (!keyReadable || strings.HasPrefix(content, "@")) {
				return true
			}
			switch {
			case !keyReadable && value.splittable:
				return true
			case !keyReadable:
				unreadQuery = true
			case key == "query":
				if graphqlRead.MatchString(content) && !value.subst && !graphqlMutation.MatchString(value.text) {
					readQuery = true
				} else {
					unreadQuery = true
				}
			}
		}
	}
	switch {
	case method == "GET" || method == "" && !hasFields:
		return false
	case endpoint == "graphql":
		return unreadQuery || !readQuery
	}
	return true
}

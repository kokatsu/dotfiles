package main

import "testing"

func TestNeedsApproval(t *testing.T) {
	for want, commands := range map[bool][]string{
		true: {
			"gh api /repos/o/r/issues/1/comments -f body=test",
			"gh api repos/o/r/issues/1/comments --raw-field body=test",
			"gh api -f body=test repos/o/r/issues/1/comments",
			"gh api -if body=test repos/o/r/issues/1/comments",
			"gh api user/repos -f name=test",
			`gh api "$R/issues" -f title=x`,
			"gh api -X DELETE repos/o/r",
			"gh api -X=DELETE repos/o/r",
			"gh api --method=patch repos/o/r",
			"gh api -X GET repos/o/r -X DELETE",
			`gh api -X "$M" repos/o/r`,
			"/usr/bin/gh api -X PUT r",
			"env gh api -X PUT r",
			"cd x && sh -c 'gh api -X POST r'",
			"for n in 1 2; do gh api -X POST r/$n; done",
			`x="$(gh api -X POST r)"`,
			// GET でもファイルは外に出る。
			"gh api -X GET search/issues -F q=@file",
			"gh api -X GET search/issues --field=q=@-",
			`gh api -X GET search/issues -F q=@"$file"`,
			"gh api -X GET repos/o/r --input file",
			"gh api graphql -F query='query($b:String!){x}' -F b=@file",
			"gh api graphql -f query='mutation{x}'",
			"gh api graphql -f query='query A{x} mutation B{y}'",
			`gh api graphql -f query="query A{x(n:$n)} mutation B{y}"`,
			`gh api graphql -f query="$query"`,
			`gh api graphql -f "query=$query"`,
			`gh api graphql -f query="$(cat q.graphql)"`,
			"gh api graphql -F query=@q.graphql",
			"gh api graphql --input body.json",
			`gh api graphql -f "$field"`,
			"gh api graphql -F n=1",
			`gh api graphql -f query="query Read{x} $(cat extra.graphql)" -f operationName=Update`,
			"gh api graphql -f query=\"query Read{x} `cat extra.graphql`\" -f operationName=Update",
			`gh api -X GET search/issues -f "${fields[@]}"`,
			`gh api -X GET search/issues -f q="${fields[@]}"`,
			`gh api -X GET search/issues -fq="${fields[@]:1}"`,
			"gh api -X GET search/issues -f ${fields[*]}",
			`gh api -X GET search/issues -f "$@"`,
			"gh api -X GET search/issues -f $FIELDS",
			`gh api repos/o/r --jq "${opts[@]}"`,
			`gh api "repos/o/${parts[@]}"`,
			"gh api $ARGS",
			`gh api "$@"`,
			`gh api -X GET "${args[@]}"`,
			`gh api repos/o/r --"$opt"`,
		},
		false: {
			"gh api repos/o/r",
			`gh api "$url"`,
			"gh api $R/pulls/1/comments --paginate --jq '.[] | .body'",
			`gh api "repos/$o/$r/contents/$f?ref=$S" -H 'Accept: application/vnd.github.raw'`,
			"gh api repos/o/r/issues?per_page=5",
			"gh api repos/o/r --jq 'select(.x == \"POST -f a=b\")'",
			"gh api -X GET search/issues -f q=test",
			"gh api -X GET search/issues -F per_page=100",
			"gh api repos/o/r/activity -X GET -f ref=refs/heads/b",
			`gh api -X GET search/issues -f q="$1"`,
			`gh api -X GET search/issues -f q="${qs[0]}" -F per_page=$n`,
			`gh api -X GET search/issues -f q="${qs[$i]}" -F per_page="${#qs[@]}"`,
			// @ をファイルとして読むのは -F だけ。
			"gh api -X GET search/issues -f q=@file",
			"gh api graphql -f query='query{viewer{login}}'",
			"gh api graphql -f query='{viewer{login}}'",
			"gh api graphql -f query='\nquery($n:Int!){x}' -F n=1",
			"gh api graphql -X POST -f query='query{x}'",
			"gh api graphql --paginate -F owner='{owner}' -F n=\"$n\" -F m=$m -f query='query($n:Int!){x}'",
			`gh api graphql -f query="query{repository(owner:\"$o\"){id}}"`,
			"gh api graphql -f query='query{__schema{mutationType{name}}}'",
			"gh pr view 1",
			"rg 'gh api -X POST' docs",
			"git commit -m 'gh api -X POST r'",
		},
	} {
		for _, command := range commands {
			if parseOrNil(command) == nil {
				t.Errorf("does not parse: %q", command)
			}
			if got := needsApproval(command); got != want {
				t.Errorf("%q: want %v, got %v", command, want, got)
			}
		}
	}
}

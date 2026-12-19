package main

// Pi は確認を求められないので、remote を変える gh と git のコマンドを止め、
// ユーザーに任せる。

import "strings"

var piGhReadOnly = wordSet(`
	status version help --version --help
	cache:list extension:list gist:list gist:view
	issue:list issue:status issue:view
	issue:artifact:download issue:artifact:list issue:artifact:view
	label:list org:list
	pr:checkout pr:checks pr:diff pr:list pr:status pr:view
	project:field-list project:item-list project:list project:view
	release:download release:list release:view
	repo:clone repo:list repo:view
	ruleset:check ruleset:list ruleset:view
	run:download run:list run:view run:watch
	search:code search:commits search:issues search:prs search:repos
	secret:list variable:get variable:list
	workflow:list workflow:view
`)

// po は modules/home/programs/git.nix の push のエイリアス。
var piGitSends = wordSet(`
	credential credential-cache credential-cache--daemon credential-netrc credential-store
	http-push imap-send po push remote-ext remote-fd remote-ftp remote-ftps remote-http
	remote-https send-email send-pack subtree
`)

func wordSet(words string) map[string]bool {
	set := map[string]bool{}
	for _, word := range strings.Fields(words) {
		set[word] = true
	}
	return set
}

func piVerdict(args []string) verdict {
	if len(args) < 2 {
		return ""
	}
	switch args[0] {
	case "gh":
		if piGhReadOnly[args[1]] || args[len(args)-1] == "--help" && len(args) <= 4 ||
			len(args) > 2 && piGhReadOnly[args[1]+":"+args[2]] ||
			len(args) > 3 && piGhReadOnly[strings.Join(args[1:4], ":")] {
			return ""
		}
		return "GH_WRITE"
	case "git":
		if rest := skipGitGlobals(args[1:]); len(rest) > 0 && piGitSends[rest[0]] {
			return "GIT_PUSH"
		}
	}
	return ""
}

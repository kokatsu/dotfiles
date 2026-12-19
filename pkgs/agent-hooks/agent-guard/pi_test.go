package main

import "testing"

func TestPi(t *testing.T) {
	ruleSet := loadRules(t)
	for want, commands := range map[string][]string{
		"block": {
			"gh pr create --fill",
			"gh pr merge 1",
			"gh issue comment 1 -b x",
			"gh issue artifact delete 1",
			"gh repo delete o/r --yes",
			"gh repo sync",
			"gh workflow run ci.yml",
			"gh auth token",
			"gh alias set d 'api -X DELETE repos/o/r'",
			"gh extension exec stack",
			"gh stack",
			"gh -R o/r pr merge 1",
			`gh pr "$X"`,
			"gh api repos/o/r",
			"gh api -X DELETE repos/o/r",
			"gh api -X POST repos/o/r/issues -f title=x",
			"gh -X DELETE api repos/o/r",
			"gh api -X GET repos/o/r -X DELETE",
			"gh api -X GET repos/o/r --input body.json",
			"timeout 5 gh pr merge 1",
			"sh -c 'gh pr merge 1'",
			"sh -c 'gh api -X DELETE repos/o/r'",
			"sh <<'EOF'\ngh api -X DELETE repos/o/r\nEOF",
			`find . -exec gh api -X DELETE r \;`,
			"echo 1 | xargs gh pr merge",
			"git push",
			"git po",
			"git -C . push --delete origin b",
			"sh -c 'git push'",
			"nix develop -c git push",
			"git send-pack origin main",
			"git subtree push --prefix d origin b",
			"git credential fill",
			"git credential-store get",
			"git http-push https://example.com/r main",
			"git imap-send",
			"GH_HOST=example.org gh api -X GET repos/o/r",
			"env GH_HOST=example.org gh api -X GET repos/o/r",
			"export GH_HOST=example.org; gh api -X GET repos/o/r",
		},
		"allow": {
			"gh",
			"gh --version",
			"gh pr create --help",
			"gh pr view 1 --json title",
			"gh pr checkout 1",
			"gh pr diff 1",
			`gh issue view "$N"`,
			"gh issue list -R o/r",
			"gh issue artifact list 1",
			"gh run view 1 --log",
			"gh search prs foo",
			"gh release download v1",
			"echo 1 | xargs gh pr view",
			"gh api -X GET repos/o/r",
			`gh api -X GET "repos/$repo" --jq .name | head -n 1`,
			"gh api -X GET repos/o/r > out.json",
			"sh -c 'gh api -X GET repos/o/r'",
			"rg gh src/",
			`rg -n "GH_HOST=" .`,
			`echo "GH_HOST=example.org"`,
			`rg gh "$dir"`,
			"git fetch",
			"git status",
			`git -C "$D" log -1`,
			`git commit -m "$MSG"`,
			"git stash push",
		},
	} {
		for _, command := range commands {
			message := checkBanned(command, ruleSet, piSkipped...)
			if (message != "") != (want == "block") {
				t.Errorf("%q: want %s, got %q", command, want, message)
			}
		}
	}
}

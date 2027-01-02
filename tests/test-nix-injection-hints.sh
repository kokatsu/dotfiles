#!/usr/bin/env bash
# tree-sitter-nix の injection は `''…''` 直前のコメントが 1 語のときだけ言語名として読む。
# `# toml: herdr` のように言語名に語を足すとハイライトが黙って消えるので、それを落とす。
# 文字列の中の `'''` や `# bash …` を開始と取り違えないよう、文字列の内外を追って判定する。

set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

lint() {
  # macOS の awk は文字列の外にあるマルチバイト文字で落ちるので、バイト単位で読ませる
  LC_ALL=C awk '
    BEGIN {
      n = split("bash sh zsh fish toml yaml json jsonc lua vim sql python ini kdl css html javascript typescript ruby", l, " ")
      for (i = 1; i <= n; i++) lang[l[i]] = 1
      q = sprintf("%c", 39)
    }
    FNR == 1 { state = "code"; hint = "" }
    {
      line = $0
      len = length(line)
      i = 1
      while (i <= len) {
        c = substr(line, i, 1)
        two = substr(line, i, 2)
        if (state == "dq") {
          if (c == "\\") { i += 2; continue }
          if (c == "\"") state = "code"
          i++
          continue
        }
        if (state == "ind") {
          if (two == q q) {
            nx = substr(line, i + 2, 1)
            if (nx == q || nx == "$") { i += 3; continue }
            if (nx == "\\") { i += 4; continue }
            state = "code"
            i += 2
            continue
          }
          i++
          continue
        }
        if (c == "#") {
          hint = substr(line, i + 1)
          sub(/^[[:space:]]+/, "", hint)
          sub(/[[:space:]]+$/, "", hint)
          hintline = FNR
          break
        }
        if (c ~ /[[:space:]]/) { i++; continue }
        if (two == q q) {
          w = tolower(hint)
          sub(/[^[:alnum:]].*/, "", w)
          if (hint != "" && (w in lang) && hint != w) {
            printf "%s:%d: injection hint must be exactly one word: # %s\n", FILENAME, hintline, hint
            bad = 1
          }
          state = "ind"
          hint = ""
          i += 2
          continue
        }
        if (c == "\"") state = "dq"
        hint = ""
        i++
      }
    }
    END { exit bad }
  ' "$@"
}

expect_fail() {
  if lint "$1" >/dev/null; then
    echo "FAIL: $2 was not reported" >&2
    exit 1
  fi
}

cat >"$work/bad.nix" <<'EOF'
{
  a = # comment
    # toml: herdr
    ''
      x = 1
    '';
}
EOF
expect_fail "$work/bad.nix" "'# toml: herdr' before ''"

cat >"$work/bad-inline.nix" <<'EOF'
{
  a =
    # toml: herdr
    ''x = 1
    '';
}
EOF
expect_fail "$work/bad-inline.nix" "'# toml: herdr' before content on the opening line"

cat >"$work/good.nix" <<'EOF'
{
  a =
    # toml
    ''
      x = 1
    '';
  # fails with EACCES. A prose comment is not a hint.
  b = ''
    # bash prose comment inside the string
    printf '''
    echo ''${HOME} ''\n
  '';
  c = "# bash: not a comment";
  d = "${f "❯"}";
}
EOF
lint "$work/good.nix"

cd "$repo_root"
git ls-files -z '*.nix' | xargs -0 bash -c "$(declare -f lint); lint \"\$@\"" _
echo "PASS: nix injection hints"

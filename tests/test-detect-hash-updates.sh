#!/usr/bin/env bash
# scripts/update-hashes.ts の detect サブコマンドを fixture で検証する。
# 実際の overlay を一時 Git リポジトリにコピーして base コミットを作り、作業ツリーを
# 書き換えてから detect を走らせ、出力の has_* / version_* / packages を照合する。

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT

failures=0
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"

# GNU (Linux/CI) と BSD (macOS) の sed -i 互換ヘルパー
sedi() {
  if sed --version 2>/dev/null | grep -q GNU; then
    sed -i "$@"
  else
    sed -i '' "$@"
  fi
}

mkdir -p "$tmp/overlays" "$tmp/pkgs/agent-hooks"
cp "$repo_root"/overlays/*.nix "$tmp/overlays/"
cp "$repo_root/pkgs/agent-hooks/go.sum" "$tmp/pkgs/agent-hooks/go.sum"
cp "$repo_root/flake.nix" "$tmp/flake.nix"
git -C "$tmp" init -q -b main
git -C "$tmp" -c user.name=test -c user.email=test@example.com add -A
git -C "$tmp" -c user.name=test -c user.email=test@example.com commit -q -m base

run_detect() {
  (cd "$tmp" && node "$repo_root/scripts/update-hashes.ts" detect "${1:-main}")
}

reset_tree() {
  git -C "$tmp" checkout -q -- .
}

expect_line() {
  local label="$1" output="$2" line="$3"
  if grep -qxF "$line" <<<"$output"; then
    pass "$label: $line"
  else
    fail "$label: expected '$line' in:"$'\n'"$output"
  fi
}

expect_absent() {
  local label="$1" output="$2" pattern="$3"
  if grep -qE "$pattern" <<<"$output"; then
    fail "$label: '$pattern' should not appear in:"$'\n'"$output"
  else
    pass "$label: no $pattern"
  fi
}

pi_fff_section='/pi-fff = _final: prev: let/,/^  };/'
pi_fff_version=$(sed -n "${pi_fff_section}{s/.*version = \"\([^\"]*\)\".*/\1/p;}" "$tmp/overlays/npm-packages.nix" | head -1)
[[ -n "$pi_fff_version" ]] || {
  echo "could not read the pi-fff version from the fixture" >&2
  exit 1
}

# 1. 変更なし
out=$(run_detect)
expect_absent "no change" "$out" '^has_'
expect_line "no change" "$out" "packages="

# 2. pi-fff の version だけ上げる
sedi "${pi_fff_section}{s/version = \"${pi_fff_version}\"/version = \"9.9.9\"/;}" "$tmp/overlays/npm-packages.nix"
out=$(run_detect)
expect_line "pi-fff bump" "$out" "has_pi_fff=true"
expect_line "pi-fff bump" "$out" "version_pi_fff=9.9.9"
expect_line "pi-fff bump" "$out" "packages=pi-fff 9.9.9"
expect_absent "pi-fff bump" "$out" '^has_(codex|claude|cssmodules|agent_hooks)'
reset_tree

codex_section='/^  codex = mkBinaryRelease/,/^  };/'
sedi "${codex_section}{s/version = \"[^\"]*\"/version = \"9.9.9\"/;}" "$tmp/overlays/binary-releases.nix"
out=$(run_detect)
expect_line "codex bump" "$out" "has_codex=true"
expect_absent "codex bump (same file)" "$out" '^has_claude_code'
reset_tree

# 3. コメントだけの変更 (パッケージ名を含む) では反応しない
printf '\n# touched: pi-fff codex claude-code\n' >>"$tmp/overlays/npm-packages.nix"
printf '\n# touched: codex claude-code\n' >>"$tmp/overlays/binary-releases.nix"
out=$(run_detect)
expect_absent "comment-only" "$out" '^has_'
reset_tree

# 4. flake.nix
printf '\n# touched\n' >>"$tmp/flake.nix"
out=$(run_detect)
expect_line "flake" "$out" "has_flake_nix=true"
expect_absent "flake" "$out" '^has_(pi_fff|codex|claude|cssmodules|agent_hooks)'
reset_tree

# 5. agent-hooks の go.sum (vendorHash はこのファイルで決まる)
printf 'example.com/dep v1.0.0 h1:x=\n' >>"$tmp/pkgs/agent-hooks/go.sum"
out=$(run_detect)
expect_line "agent-hooks go.sum" "$out" "has_agent_hooks=true"
expect_line "agent-hooks go.sum" "$out" "packages=agent-hooks"
expect_absent "agent-hooks go.sum" "$out" '^has_codex='
reset_tree

# 6. 不正な version は fail closed
sedi "${pi_fff_section}{s/version = \"${pi_fff_version}\"/version = \"9.9.9; rm -rf \/\"/;}" "$tmp/overlays/npm-packages.nix"
if run_detect >/dev/null 2>&1; then
  fail "invalid version should make detect exit non-zero"
else
  pass "invalid version makes detect exit non-zero"
fi
reset_tree

if run_detect no-such-base >/dev/null 2>&1; then
  fail "invalid base should make detect fail"
else
  pass "invalid base makes detect fail"
fi

sedi "${pi_fff_section}{/version = /d;}" "$tmp/overlays/npm-packages.nix"
if run_detect >/dev/null 2>&1; then
  fail "missing current version should make detect fail"
else
  pass "missing current version makes detect fail"
fi
reset_tree

cat >>"$tmp/overlays/npm-packages.nix" <<'DUPLICATE'
  pi-fff = _final: prev: let
    version = "9.9.9";
  };
DUPLICATE
if run_detect >/dev/null 2>&1; then
  fail "duplicate package should make detect fail"
else
  pass "duplicate package makes detect fail"
fi
reset_tree

git -C "$tmp" rm -q overlays/source-builds.nix
git -C "$tmp" -c user.name=test -c user.email=test@example.com commit -q -m 'base without source packages'
cp "$repo_root/overlays/source-builds.nix" "$tmp/overlays/source-builds.nix"
out=$(run_detect)
expect_line "new source file" "$out" 'has_cssmodules_language_server=true'
expect_absent "new source file" "$out" '^has_(pi_fff|codex|claude|agent_hooks)'

if [[ $failures -gt 0 ]]; then
  echo "detect-hash-updates tests: $failures failure(s)" >&2
  exit 1
fi
echo "detect-hash-updates tests passed"

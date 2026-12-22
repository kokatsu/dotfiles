#!/usr/bin/env bash
# sync-flake-inputs.sh の終了コードと出力を、一時リポジトリと偽の nix で確認する
set -eEuo pipefail
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"
trap 'report_failure "$LINENO"' ERR
sync=$(git rev-parse --show-toplevel)/scripts/sync-flake-inputs.sh
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
mkdir "$test_dir/bin"

git init -q -b main "$test_dir/work"
cd "$test_dir/work"
git config user.name fixture
git config user.email fixture@example.com
# nixpkgs のようにノード名が input 名と違うもの、follows (配列)、タグのない input を含める
write_lock() {
  jq -n --arg hermes "$1" --arg herdr "$2" --arg rev "$3" '{root: "root", nodes: {
    root: {inputs: {"hermes-agent": "hermes-agent", herdr: "herdr", nixpkgs: "nixpkgs_2", alias: ["herdr", "nixpkgs"], plain: "plain"}},
    "hermes-agent": {original: {repo: "hermes-agent", ref: $hermes}},
    herdr: {original: {repo: "herdr", ref: $herdr}},
    nixpkgs: {original: {repo: "nixpkgs", ref: "other"}},
    nixpkgs_2: {original: {repo: "nixpkgs", ref: "unstable"}, locked: {rev: $rev}},
    plain: {original: {repo: "plain"}}
  }}'
}
write_lock v1.0.0 v0.1.0 old >flake.lock
git add flake.lock
git commit -qm base

cat >"$test_dir/bin/nix" <<'MOCK'
#!/usr/bin/env bash
[[ $* == 'flake lock' && -f $NEW_LOCK ]] || exit 23
cp "$NEW_LOCK" flake.lock
MOCK
chmod +x "$test_dir/bin/nix"
export PATH="$test_dir/bin:$PATH" NEW_LOCK="$test_dir/new.lock"

if bash "$sync" HEAD "$test_dir/out" 2>/dev/null; then unexpected_success "$LINENO"; fi
[[ ! -e $test_dir/out ]]

expect_extra() {
  : >"$test_dir/out"
  bash "$sync" HEAD "$test_dir/out"
  expect_eq "$1" "extra_packages=$2" "$(<"$test_dir/out")"
}
# rev だけの更新は名前に出さない
write_lock v1.0.0 v0.1.0 new >"$NEW_LOCK"
expect_extra 'no changed input' ''
write_lock v2.0.0 v0.1.0 old >"$NEW_LOCK"
expect_extra 'one changed input' 'hermes-agent v2.0.0'
# 先行ステップが lock を更新済みでも、base と比べて拾う
expect_extra 'lock already updated' 'hermes-agent v2.0.0'
write_lock v2.0.0 v0.2.0 old >"$NEW_LOCK"
expect_extra 'two changed inputs' 'hermes-agent v2.0.0, herdr v0.2.0'

if bash "$sync" no-such-base "$test_dir/out-bad-base" 2>/dev/null; then unexpected_success "$LINENO"; fi
[[ ! -e $test_dir/out-bad-base ]]
printf 'sync-flake-inputs tests passed\n'

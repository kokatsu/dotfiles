#!/usr/bin/env bash
# sync-flake-inputs.sh の終了コードと出力を、一時リポジトリと偽の nix で確認する
set -eEuo pipefail
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"
trap 'report_failure "$LINENO"' ERR
repo_root=$(git rev-parse --show-toplevel)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
mkdir -p "$test_dir/bin"

git init -q -b main "$test_dir/work"
cd "$test_dir/work"
git config user.name fixture
git config user.email fixture@example.com
write_flake() {
  cat >flake.nix <<EOF
  hermes-agent = {
    url = "github:NousResearch/hermes-agent/$1";
  };
  herdr = {
    url = "github:herdrdev/herdr/$2";
  };
  nixpkgs.url = "short-form";
EOF
}
write_flake v1.0.0 v0.1.0
git add flake.nix
git commit -qm base
git branch pr
write_flake v1.0.0 v0.2.0
git commit -qam 'main updates herdr'
git switch -q pr
write_flake v2.0.0 v0.1.0
git commit -qam 'PR updates hermes-agent'
base=$(git merge-base main HEAD)

cat >"$test_dir/bin/nix" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_TEST_DIR/nix-calls"
MOCK
printf '#!/usr/bin/env bash\nexit 23\n' >"$test_dir/bin/node"
chmod +x "$test_dir/bin/"*
export PATH="$test_dir/bin:$PATH" SYNC_TEST_DIR="$test_dir"
if bash "$repo_root/scripts/sync-flake-inputs.sh" "$base" "$test_dir/out-fail" 2>/dev/null; then
  echo "sync must fail when the flake parser fails" >&2
  exit 1
fi
[[ ! -e "$test_dir/nix-calls" ]]
rm "$test_dir/bin/node"

# 変わった input だけを nix flake update に渡し、名前とタグを出力する
bash "$repo_root/scripts/sync-flake-inputs.sh" "$base" "$test_dir/out-ok"
grep -Fxq 'extra_packages=hermes-agent v2.0.0' "$test_dir/out-ok"
grep -Fxq 'flake update hermes-agent' "$test_dir/nix-calls"
printf 'sync-flake-inputs tests passed\n'

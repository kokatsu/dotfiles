#!/usr/bin/env bash
# sync-flake-inputs.sh の終了コードと出力を、偽の origin と偽の nix で確認する
set -eEuo pipefail
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"
trap 'report_failure "$LINENO"' ERR
repo_root=$(git rev-parse --show-toplevel)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
mkdir -p "$test_dir/bin"

# origin/main に旧 flake.nix、作業ツリーに新 flake.nix を用意する
git init -q "$test_dir/origin"
git -C "$test_dir/origin" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
git -C "$test_dir/origin" branch -M main
printf '  hermes-agent = {\n    url = "github:NousResearch/hermes-agent/v1.0.0";\n  };\n' >"$test_dir/origin/flake.nix"
git -C "$test_dir/origin" add flake.nix
git -C "$test_dir/origin" -c user.name=t -c user.email=t@example.com commit -q -m flake
git clone -q "$test_dir/origin" "$test_dir/work"
printf '  hermes-agent = {\n    url = "github:NousResearch/hermes-agent/v2.0.0";\n  };\n  nixpkgs.url = "short-form";\n' >"$test_dir/work/flake.nix"

cat >"$test_dir/bin/nix" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_TEST_DIR/nix-calls"
MOCK
printf '#!/usr/bin/env bash\nexit 23\n' >"$test_dir/bin/node"
chmod +x "$test_dir/bin/"*
export PATH="$test_dir/bin:$PATH" SYNC_TEST_DIR="$test_dir"
cd "$test_dir/work"

if bash "$repo_root/scripts/sync-flake-inputs.sh" "$test_dir/out-fail" 2>/dev/null; then
  echo "sync must fail when the flake parser fails" >&2
  exit 1
fi
[[ ! -e "$test_dir/nix-calls" ]]
rm "$test_dir/bin/node"

# 変わった input だけを nix flake update に渡し、名前とタグを出力する
bash "$repo_root/scripts/sync-flake-inputs.sh" "$test_dir/out-ok"
grep -Fxq 'extra_packages=hermes-agent v2.0.0' "$test_dir/out-ok"
grep -Fxq 'flake update hermes-agent' "$test_dir/nix-calls"
printf 'sync-flake-inputs tests passed\n'

#!/usr/bin/env bash
set -eEuo pipefail
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"
trap 'report_failure "$LINENO"' ERR

repo_root=$(git rev-parse --show-toplevel)
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
mkdir -p "$test_dir/bin"
export PATH="$test_dir/bin:$PATH"
export XDG_CACHE_HOME="$test_dir"
printf 'fable-default' >"$test_dir/claude-fable-usage.default"
cat >"$test_dir/bin/cc-statusline" <<'STUB'
#!/usr/bin/env bash
printf 'top\nweekly'
STUB
chmod +x "$test_dir/bin/cc-statusline"

failures=0
check() {
  local theme=$1 sgr=$2 file=$3 want got
  want=$(printf 'top\nweekly \033[%sm|\033[0m fable-%s' "$sgr" "$file")
  got=$(CC_STATUSLINE_THEME=$theme bash "$repo_root/.config/claude/statusline.sh")
  if [[ $got == "$want" ]]; then pass "separator for '$theme'"; else fail "separator for '$theme': $(printf %q "$got")"; fi
}

check '' '2' default
check tokyonight-night '2' default

((failures == 0))

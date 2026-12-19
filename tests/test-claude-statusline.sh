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
# 実行する端末 (Rex、Herdr)、コストとテーマの設定に結果を左右させない
unset REX_BLOCK HERDR_PANE_ID CC_STATUSLINE_SHOW_COST CC_STATUSLINE_THEME
for name in catppuccin-macchiato catppuccin-latte default; do
  printf 'fable-%s' "$name" >"$test_dir/claude-fable-usage.$name"
done
cat >"$test_dir/bin/cc-statusline" <<'STUB'
#!/usr/bin/env bash
printf 'top\nweekly'
STUB
chmod +x "$test_dir/bin/cc-statusline"

failures=0
check() {
  local theme=$1 sgr=$2 file=$3 want got
  want=$(printf 'top\nweekly \033[%sm|\033[0m fable-%s' "$sgr" "$file")
  got=$(CC_STATUSLINE_THEME=$theme bash "$repo_root/config/claude/statusline.sh")
  if [[ $got == "$want" ]]; then pass "separator for '$theme'"; else fail "separator for '$theme': $(printf %q "$got")"; fi
}

check catppuccin-macchiato '38;2;110;115;141' catppuccin-macchiato
check catppuccin-latte '38;2;156;160;176' catppuccin-latte
check '' '2' default
check constructor '2' default

# Herdr は当日のコストをタブ行に 1 か所だけ出す。そこがない Rex 単独のときだけ、
# コストの行を最後に足す。応答前の Fable の行は、コストの行があっても独立した行のまま残す
cat >"$test_dir/bin/cc-statusline" <<'STUB'
#!/usr/bin/env bash
# 本物と同じく、入力が空ならコストの行だけ、そうでなければコストの行を最後に足す
if [[ -z $(cat) ]]; then
  printf 'cost'
  exit
fi
printf 'top'
[[ ${CC_STATUSLINE_SHOW_COST-} == 0 ]] || printf '\ncost'
STUB
check_cost() {
  local want got
  want=$(printf '%b' "$1")
  shift
  got=$(env "$@" bash "$repo_root/config/claude/statusline.sh" <<<'{}')
  if [[ $got == "$want" ]]; then pass "cost with ${*:-no terminal}"; else fail "cost with $*: $(printf %q "$got")"; fi
}
check_cost 'top\nfable-default'
check_cost 'top\nfable-default\ncost' REX_BLOCK=block:1
check_cost 'top\nfable-default' REX_BLOCK=block:1 HERDR_PANE_ID=p1
check_cost 'top\nfable-default' REX_BLOCK=block:1 CC_STATUSLINE_SHOW_COST=0

((failures == 0))

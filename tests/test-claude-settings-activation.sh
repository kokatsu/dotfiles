#!/usr/bin/env bash
set -eEuo pipefail
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"
trap 'report_failure "$LINENO"' ERR

# mergeClaudeSettings が宣言を settings.json の実ファイルへマージし、Claude Code の書き戻しと
# 宣言の変更を区別することを確かめる。活性化スクリプトから関数だけを取り出して動かす
repo_root=$(git rev-parse --show-toplevel)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

nix eval --raw "$repo_root#homes.ci.config.home.activation.mergeClaudeSettings.data" \
  >"$test_dir/activation.sh"
if ! awk '/^mergeClaudeSettings\(\) \{$/ { body = 1 } body { print } body && /^}$/ { body = 0; done = 1 } END { exit !done }' \
  "$test_dir/activation.sh" >"$test_dir/merge.sh"; then
  echo 'Could not extract mergeClaudeSettings from the Home Manager activation script' >&2
  exit 1
fi
grep -Eq '^mergeClaudeSettings /[^ ]*/\.config/claude/settings\.json /[^ ]*/\.local/share/claude-settings/settings\.json /[^ ]*/\.local/state/claude-settings/declared\.json$' \
  "$test_dir/activation.sh"
# shellcheck source=/dev/null
source "$test_dir/merge.sh"
# shellcheck disable=SC2329 # called by mergeClaudeSettings
warnEcho() { printf '%s\n' "$*" >>"$test_dir/warnings"; }
export DRY_RUN_CMD=''

target="$test_dir/claude/settings.json"
declared="$test_dir/declared.json"
state="$test_dir/state/declared.json"
mkdir -p "$test_dir/claude"

declare_settings() { jq -n "$1" >"$declared"; }
merge() {
  : >"$test_dir/warnings"
  mergeClaudeSettings "$target" "$declared" "$state"
}
expect_settings() {
  if ! jq -e --argjson want "$(jq -n "$2")" '. == $want' "$target" >/dev/null; then
    printf '%s: unexpected settings\n--- expected\n%s\n--- actual\n%s\n' "$1" "$(jq -n "$2")" "$(cat "$target")" >&2
    exit 1
  fi
}
expect_warnings() {
  local want
  want=$(printf '%s\n' "${@:2}" | sed '/^$/d')
  if [[ $(cat "$test_dir/warnings") != "$want" ]]; then
    printf '%s: unexpected warnings\n--- expected\n%s\n--- actual\n%s\n' "$1" "$want" "$(cat "$test_dir/warnings")" >&2
    exit 1
  fi
}
written_back='Claude Code が書き換えた設定を宣言の値に戻しました:'

base='{theme: "dark", model: "opus", permissions: {allow: ["Read"]}, env: {A: "1"}}'

# 作業ツリーへのリンクだった実ファイルを、リンク先を書き換えずに置き換える。控えがないので何も消さない
printf '{"theme":"dark","model":"opus","permissions":{"allow":["Read"]},"old":true}\n' >"$test_dir/repo-settings.json"
cp "$test_dir/repo-settings.json" "$test_dir/repo-settings.orig"
ln -s "$test_dir/repo-settings.json" "$target"
declare_settings "$base"
merge
[[ ! -L $target && -f $target ]]
cmp "$test_dir/repo-settings.json" "$test_dir/repo-settings.orig"
expect_settings 'migrated link' "$base"' + {old: true}'
expect_warnings 'migrated link'
cmp "$declared" "$state"
[[ $(stat -c '%a' "$target" 2>/dev/null || stat -f '%Lp' "$target") == 600 ]]

# 変わっていなければバイト単位で同じまま
cp "$target" "$test_dir/once.json"
merge
cmp "$target" "$test_dir/once.json"
expect_warnings 'reapplied'

# 宣言にある値の書き戻しは宣言に戻し、捨てる値を警告に出す。配列は丸ごと置き換える。
# 宣言にない値は Claude Code のものとして残す
jq '.theme = "light" | .permissions.allow += ["Bash(ls)"] | .feedbackSurveyState = {seen: 1} | .env.B = "2"' \
  "$target" >"$test_dir/edited.json"
cp "$test_dir/edited.json" "$target"
merge
expect_settings 'written back' "$base"' + {old: true, feedbackSurveyState: {seen: 1}} | .env.B = "2"'
expect_warnings 'written back' \
  "$written_back .theme = \"light\"" \
  "$written_back .permissions.allow = [\"Read\",\"Bash(ls)\"]"

# 宣言の変更は警告なしで届く
declare_settings "$base"' | .model = "fable"'
merge
expect_settings 'declaration changed' "$base"' + {old: true, feedbackSurveyState: {seen: 1}} | .env.B = "2" | .model = "fable"'
expect_warnings 'declaration changed'

# 宣言から消した値は、書き戻されていなければ消し、書き戻されていれば残して警告する
jq '.env.A = "local"' "$target" >"$test_dir/edited.json"
cp "$test_dir/edited.json" "$target"
declare_settings '{theme: "dark", permissions: {allow: ["Read"]}}'
merge
expect_settings 'declaration removed' '{theme: "dark", permissions: {allow: ["Read"]}, old: true, feedbackSurveyState: {seen: 1}, env: {A: "local", B: "2"}}'
expect_warnings 'declaration removed' '宣言から消しましたが、Claude Code が書き換えていたので残しました: .env'

# ドライランは何も書かない
cp "$target" "$test_dir/before-dry.json"
cp "$state" "$test_dir/state-before-dry.json"
declare_settings '{theme: "contrast"}'
DRY_RUN_CMD='echo' merge >/dev/null
cmp "$target" "$test_dir/before-dry.json"
cmp "$state" "$test_dir/state-before-dry.json"

# 壊れた実ファイルや控えは置き換えず、控えも進めない
expect_rejected() {
  cp "$target" "$test_dir/rejected-before.json"
  cp "$state" "$test_dir/rejected-state.json"
  if merge 2>"$test_dir/rejected.err"; then unexpected_success "$2"; fi
  grep -q "$3" "$test_dir/rejected.err"
  cmp "$target" "$test_dir/rejected-before.json"
  cmp "$state" "$test_dir/rejected-state.json"
  if compgen -G "$test_dir/claude/settings.json.*" >/dev/null; then
    echo "$1: the failed merge left a temporary file next to settings.json" >&2
    exit 1
  fi
}
printf '{' >"$target"
expect_rejected 'unparsable settings.json' "$LINENO" 'Unfinished JSON term'
for broken in '' 'null' 'false' '[]' '{} {}'; do
  printf '%s' "$broken" >"$target"
  expect_rejected "settings.json '$broken'" "$LINENO" 'settings.json is not one JSON object'
done
printf '{}\n' >"$target"
cp "$state" "$test_dir/good-state.json"
printf 'null' >"$state"
expect_rejected 'null previous declaration' "$LINENO" 'the previous declaration is not one JSON object'
cp "$test_dir/good-state.json" "$state"

# 控えを書けなければ実ファイルも置き換えない
printf '{"theme":"light"}\n' >"$target"
cp "$target" "$test_dir/unwritable-before.json"
: >"$test_dir/blocker"
if mergeClaudeSettings "$target" "$declared" "$test_dir/blocker/declared.json" 2>/dev/null; then unexpected_success "$LINENO"; fi
cmp "$target" "$test_dir/unwritable-before.json"

# 宣言の形が変わっても、今回の宣言は削除に巻き込まれない
shape_case() {
  printf '%s\n' "$1" >"$state"
  printf '%s\n' "$1" >"$target"
  declare_settings "$2"
  merge
  expect_settings "$3" "$2"
  expect_warnings "$3"
}
shape_case '{"env":{}}' '{env: {A: "1"}}' 'empty object filled'
shape_case '{"a":1}' '{a: {b: 2}}' 'scalar became object'
shape_case '{"a":{"b":1}}' '{a: "x"}' 'object became scalar'

# オブジェクトを丸ごと宣言から消すと空の親を残さない。Claude Code が足した兄弟は残る
printf '{"keep":1,"statusLine":{"type":"command","command":"x"},"mk":{"old":{"source":{"source":"github"}},"other":1}}\n' >"$state"
printf '{"keep":1,"statusLine":{"type":"command","command":"x"},"mk":{"old":{"source":{"source":"github"}},"other":1,"mine":{}}}\n' >"$target"
declare_settings '{keep: 1, mk: {other: 1}}'
merge
expect_settings 'object removed' '{keep: 1, mk: {other: 1, mine: {}}}'
expect_warnings 'object removed'

# 一部が書き戻されたオブジェクトを宣言から消しても、必須のキーを欠いた形にせず丸ごと残す
printf '{"keep":1,"statusLine":{"type":"command","command":"x"}}\n' >"$state"
printf '{"keep":1,"statusLine":{"type":"command","command":"local"}}\n' >"$target"
declare_settings '{keep: 1}'
merge
expect_settings 'partly written back object removed' '{keep: 1, statusLine: {type: "command", command: "local"}}'
expect_warnings 'partly written back object removed' '宣言から消しましたが、Claude Code が書き換えていたので残しました: .statusLine'

# キーを足しただけでも書き戻しとみなし、丸ごと残す
printf '{"keep":1,"statusLine":{"type":"command","command":"x"}}\n' >"$state"
printf '{"keep":1,"statusLine":{"type":"command","command":"x","padding":0}}\n' >"$target"
merge
expect_settings 'extended object removed' '{keep: 1, statusLine: {type: "command", command: "x", padding: 0}}'
expect_warnings 'extended object removed' '宣言から消しましたが、Claude Code が書き換えていたので残しました: .statusLine'

# 実ファイルがなければ宣言をそのまま書く
rm -f "$target"
declare_settings '{theme: "contrast"}'
merge
expect_settings 'missing settings' '{theme: "contrast"}'
expect_warnings 'missing settings'

printf 'Claude Code settings activation tests passed\n'

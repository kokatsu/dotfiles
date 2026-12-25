#!/usr/bin/env bash
set -euo pipefail

# status-watch が不完全な応答でキャッシュを書き換えず、他のサービスの更新を
# 続け、次の正常な応答で復旧することを file:// の応答で確かめる。
# 書いたキャッシュをそのまま Alt+I (status-open.sh) と WezTerm の表示関数 (format.lua) に
# 渡し、状態の判定と期限の扱いが両者で一致することも確かめる。

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

failures=0
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"

# format.lua は macOS では ~/.cache/status-watch を読む
cache="$test_dir/home/.cache/status-watch"
services=(status openai github)
mkdir -p "$test_dir/bin"
export STATUS_WATCH_STATUS_DIR="$cache"
export STATUS_WATCH_CLAUDE_URL="file://$test_dir/status.response"
export STATUS_WATCH_OPENAI_URL="file://$test_dir/openai.response"
export STATUS_WATCH_GITHUB_URL="file://$test_dir/github.response"

# 同じ秒に書かれると last_updated の不変を確かめられないので、呼び出し側が時刻を決める
cat >"$test_dir/bin/date" <<'MOCK'
#!/usr/bin/env bash
[[ $* == +%s ]] || exit 1
echo "$TEST_NOW"
MOCK
chmod +x "$test_dir/bin/date"
export PATH="$test_dir/bin:$PATH"

respond_all() {
  local service
  for service in "${services[@]}"; do
    printf '{"status":{"indicator":"%s","description":"d"}}\n' "$1" >"$test_dir/$service.response"
  done
}

check() {
  TEST_NOW=$1 "$repo_root/pkgs/status-watch/status-watch" check 2>/dev/null
}

cached() {
  jq -c '[.state, .expires_at]' "$cache/$1.json"
}

expect_cached() {
  local actual
  actual=$(cached "$2") || actual=unreadable
  if [[ "$actual" == "$3" ]]; then
    pass "$1"
  else
    fail "$1: expected $3, got $actual"
  fi
}

expect_rejected() {
  local name=$1 body=$2 target=$3 service

  respond_all major
  check 100 || fail "$target: $name: setup failed"
  cp -p "$cache/$target.json" "$test_dir/before"

  respond_all minor
  printf '%s' "$body" >"$test_dir/$target.response"
  if check 200; then
    fail "$target: $name: check should fail"
  else
    pass "$target: $name: check fails"
  fi

  if cmp -s "$test_dir/before" "$cache/$target.json"; then
    pass "$target: $name: cache is unchanged"
  else
    fail "$target: $name: cache was rewritten"
  fi
  for service in "${services[@]}"; do
    [[ "$service" == "$target" ]] ||
      expect_cached "$target: $name: $service is updated" "$service" '["minor",1100]'
  done

  respond_all none
  if check 300; then
    pass "$target: $name: next check succeeds"
  else
    fail "$target: $name: next check should succeed"
  fi
  expect_cached "$target: $name: cache recovers" "$target" '["none",1200]'
}

valid='{"status":{"indicator":"none"}}'
for service in "${services[@]}"; do
  expect_rejected "empty body" '' "$service"
  expect_rejected "broken JSON" '{' "$service"
  expect_rejected "empty object" '{}' "$service"
  expect_rejected "array" '[]' "$service"
  expect_rejected "two objects" "$valid $valid" "$service"
  expect_rejected "empty indicator" '{"status":{"indicator":""}}' "$service"
  expect_rejected "non-string indicator" '{"status":{"indicator":1}}' "$service"
done

# Alt+I の通知と開く URL、WezTerm のアイコン色を偽物の時刻で集める。
# lib.sh の open_url は uname が Darwin でなければ PATH の wsl-open を使う
cat >"$test_dir/bin/herdr" <<'MOCK'
#!/usr/bin/env bash
jq -cn --args '$ARGS.positional[2:] | if .[1] == "--body" then [.[0], .[2]] else [.[0]] end' -- "$@" >>"$TEST_LOG"
MOCK
cat >"$test_dir/bin/wsl-open" <<'MOCK'
#!/usr/bin/env bash
[[ $1 != "${TEST_UNOPENABLE_URL:-}" ]] || exit 1
printf 'open %s\n' "$@" >>"$TEST_LOG"
MOCK
cat >"$test_dir/bin/uname" <<'MOCK'
#!/usr/bin/env bash
echo Linux
MOCK
chmod +x "$test_dir/bin/"*
export TEST_LOG="$test_dir/views"
export HERDR_BIN_PATH="$test_dir/bin/herdr"
unset REX_ORIGIN_BLOCK

respond() {
  printf '%s' "$2" >"$test_dir/$1.response"
}

# expect_views <確認名> <現在時刻> <Claude OpenAI GitHub の色> <通知の JSON 配列> [開く URL...]
# status-open.sh が失敗で終わるときは、通知の次の行に "exit <終了コード>" を続ける
expect_views() {
  local label=$1 now=$2 want_colors=$3 want_notice=$4 colors views
  shift 4
  colors=$(HOME="$test_dir/home" nvim --headless --clean -l "$repo_root/tests/wezterm-service-status.lua" \
    "$repo_root/config/wezterm/format.lua" "$now" 2>&1 | awk '{ print $2 }' | paste -sd' ' -)
  : >"$TEST_LOG"
  TEST_NOW=$now bash "$repo_root/config/terminal/scripts/status-open.sh" || echo "exit $?" >>"$TEST_LOG"
  views=$(cat "$TEST_LOG")
  if [[ $colors == "$want_colors" ]]; then
    pass "$label: WezTerm colors"
  else
    fail "$label: WezTerm colors: expected $want_colors, got $colors"
  fi
  if [[ $views == "$(printf '%s\n' "${@/#/open }" "$want_notice" | sed '/^$/d')" ]]; then
    pass "$label: Alt+I"
  else
    fail "$label: Alt+I: got $views"
  fi
}

claude=https://status.claude.com/
openai=https://status.openai.com/
github=https://www.githubstatus.com/

respond_all none
check 2000 || fail 'healthy: check failed'
expect_views healthy 2000 'green green green' '["3 サービスすべて正常です"]'

# indicator を優先し、次に incident、最後に component の最も深刻なものを見る
respond status '{"status":{"indicator":"minor"},"incidents":[{"name":"i","impact":"critical","status":"investigating"}]}'
respond openai '{"status":{"indicator":"none"},"incidents":[{"impact":"minor"},{"impact":"critical"}],"components":[{"name":"c","status":"major_outage"}]}'
respond github '{"status":{"indicator":"none"},"components":[{"status":"operational"},{"status":"under_maintenance"},{"status":"partial_outage"}]}'
check 3000 || fail 'multiple outages: check failed'
expect_views 'multiple outages' 3000 'yellow red peach' '["Statuspage を開きました: Claude OpenAI GitHub"]' \
  "$claude" "$openai" "$github"
TEST_UNOPENABLE_URL=$claude expect_views 'first page fails to open' 3000 'yellow red peach' \
  $'["Statuspage を開けませんでした: Claude"]\nexit 1' "$openai" "$github"

# メンテナンスの色を保ち、知らない値は minor として扱う
respond status '{"status":{"indicator":"none"},"components":[{"status":"under_maintenance"}]}'
respond openai '{"status":{"indicator":"none"},"incidents":[{"impact":"unexpected"}]}'
respond github '{"status":{"indicator":"none"}}'
check 4000 || fail 'maintenance: check failed'
expect_views maintenance 4000 'sky yellow green' '["Statuspage を開きました: Claude OpenAI"]' "$claude" "$openai"

# incident は component より優先する。欠けた深刻さは知らない値と同じく minor として扱い、
# 同じ配列のほかの障害を隠さない
respond status '{"status":{"indicator":"none"},"incidents":[{"impact":"minor"}],"components":[{"status":"major_outage"}]}'
respond openai '{"status":{"indicator":"none"},"incidents":[{"impact":"critical"},{"name":"no impact"}]}'
respond github '{"status":{"indicator":"none"},"components":[{"status":null}]}'
check 4000 || fail 'incident precedence and missing severity: check failed'
expect_views 'incident precedence and missing severity' 4000 'yellow red yellow' \
  '["Statuspage を開きました: Claude OpenAI GitHub"]' "$claude" "$openai" "$github"

respond status '{"status":{"indicator":"none"},"components":[{"status":"under_maintenance"}]}'
respond openai '{"status":{"indicator":"none"},"incidents":[{"impact":"unexpected"}]}'
respond github '{"status":{"indicator":"none"}}'
check 4000 || fail 'maintenance again: check failed'

# 更新から 900 秒までは有効、901 秒で期限切れ
expect_views 'expiry boundary 900s' 4900 'sky yellow green' '["Statuspage を開きました: Claude OpenAI"]' "$claude" "$openai"
expect_views 'expiry boundary 901s' 4901 'overlay1 overlay1 overlay1' '["状態を確認できません: Claude OpenAI GitHub"]'

# 取得に失敗したサービスは前回のファイルと期限を保ち、他のサービスは更新される
respond_all major
respond github '{'
if check 5000; then fail 'partial failure: check should fail'; fi
expect_views 'partial failure' 5000 'peach peach overlay1' '["Statuspage を開きました: Claude OpenAI","確認できません: GitHub"]' \
  "$claude" "$openai"

respond_all none
check 6000 || fail 'recovery: check failed'
expect_views recovery 6000 'green green green' '["3 サービスすべて正常です"]'

# 期限を持たない旧形式のキャッシュは、次の取得まで確認不能とする
printf '{"indicator":"none","last_updated":6000,"components":[],"incidents":[]}\n' >"$cache/status.json"
expect_views 'old cache format' 6000 'overlay1 green green' '["正常です: OpenAI GitHub","確認できません: Claude"]'
check 7000 || fail 'old cache format: check failed'
expect_views 'old cache format replaced' 7000 'green green green' '["3 サービスすべて正常です"]'

# 障害、正常、期限切れの障害が 1 件ずつ混ざるときは、有効な障害だけを開く
respond status '{"status":{"indicator":"major"}}'
respond openai '{"status":{"indicator":"none"}}'
respond github '{"status":{"indicator":"major"}}'
check 8000 || fail 'mixed: check failed'
respond github '{'
if check 8901; then fail 'mixed: check should fail'; fi
expect_views mixed 8901 'peach green overlay1' '["Statuspage を開きました: Claude","確認できません: GitHub"]' "$claude"
TEST_UNOPENABLE_URL=$claude expect_views 'only page fails to open' 8901 'peach green overlay1' \
  $'["Statuspage を開けませんでした: Claude","確認できません: GitHub"]\nexit 1'

# 欠損と読み取り失敗は確認不能とし、異常なしと断定しない
respond_all none
check 9000 || fail 'missing and broken cache: check failed'
rm "$cache/openai.json"
printf '{' >"$cache/github.json"
expect_views 'missing and broken cache' 9000 'green overlay1 overlay1' '["正常です: Claude","確認できません: OpenAI GitHub"]'

finish status-watch

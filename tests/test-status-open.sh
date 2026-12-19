#!/usr/bin/env bash
set -eEuo pipefail
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"
trap 'report_failure "$LINENO"' ERR

# status-open.sh (Alt+I) が status-watch のキャッシュから組み立てる通知と、開く URL を確かめる。
# 時刻、Herdr の通知、URL を開く処理を偽物に差し替え、実ブラウザは起動しない。
# lib.sh の open_url は uname が Darwin でなければ PATH の wsl-open を使う
repo_root=$(git rev-parse --show-toplevel)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
mkdir -p "$test_dir/bin" "$test_dir/status"
export TEST_DIR="$test_dir"
export TEST_NOW=1000000
export HERDR_BIN_PATH="$test_dir/bin/herdr"
export STATUS_WATCH_STATUS_DIR="$test_dir/status"
unset REX_ORIGIN_BLOCK

cat >"$test_dir/bin/herdr" <<'EOF'
#!/usr/bin/env bash
jq -cn --args '$ARGS.positional' -- "$@" >>"$TEST_DIR/notified.jsonl"
EOF
cat >"$test_dir/bin/wsl-open" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$TEST_DIR/opened"
EOF
cat >"$test_dir/bin/uname" <<'EOF'
#!/usr/bin/env bash
echo Linux
EOF
cat >"$test_dir/bin/date" <<'EOF'
#!/usr/bin/env bash
[[ $* == +%s ]] || exit 1
echo "$TEST_NOW"
EOF
chmod +x "$test_dir/bin/"*

# cache <file> <経過秒> [state]。status-watch と同じく期限は更新の 900 秒後
cache() {
  jq -n --arg state "${3:-none}" --argjson expires $((TEST_NOW - $2 + 900)) \
    '{state: $state, expires_at: $expires}' >"$test_dir/status/$1"
}

# run <確認名> <期待する通知の JSON 配列> [期待する URL...]
run() {
  local label=$1 want=$2 got opened
  shift 2
  : >"$test_dir/notified.jsonl"
  : >"$test_dir/opened"
  PATH="$test_dir/bin:$PATH" bash "$repo_root/config/terminal/scripts/status-open.sh"
  got=$(jq -c '.[2:] | if .[1] == "--body" then [.[0], .[2]] else [.[0]] end' "$test_dir/notified.jsonl")
  if [[ $got != "$want" ]]; then
    printf '%s: unexpected notification\n--- expected\n%s\n--- actual\n%s\n' "$label" "$want" "$got" >&2
    exit 1
  fi
  opened=$(cat "$test_dir/opened")
  if [[ $opened != "$(printf '%s\n' "$@" | sed '/^$/d')" ]]; then
    printf '%s: unexpected URLs\n--- expected\n%s\n--- actual\n%s\n' "$label" "$*" "$opened" >&2
    exit 1
  fi
}

reset() { find "$test_dir/status" -type f -delete; }

# 更新から 900 秒までは有効
cache status.json 0
cache openai.json 300
cache github.json 900
run 'all healthy' '["3 サービスすべて正常です"]'

# 欠損、読み取り失敗、期限切れはどれも確認不能とし、異常なしと断定しない
reset
printf '{' >"$test_dir/status/openai.json"
cache github.json 901
run 'none confirmed' '["状態を確認できません: Claude OpenAI GitHub"]'

reset
cache status.json 0
run 'partly confirmed' '["正常です: Claude","確認できません: OpenAI GitHub"]'

# none 以外の状態はメンテナンスも含めて開く
reset
cache status.json 0 minor
cache openai.json 0 maintenance
cache github.json 0 critical
run 'all degraded' '["Statuspage を開きました: Claude OpenAI GitHub"]' \
  https://status.claude.com/ https://status.openai.com/ https://www.githubstatus.com/

# 期限切れのデータは古い異常を理由に開かない
reset
cache status.json 0 major
cache openai.json 0
cache github.json 901 major
run 'degraded and unconfirmed' '["Statuspage を開きました: Claude","確認できません: GitHub"]' \
  https://status.claude.com/

# 期限を持たない旧形式のキャッシュは、次の取得まで確認不能とする
reset
cache status.json 0
cache openai.json 0
printf '{"indicator":"major","last_updated":%s,"components":[],"incidents":[]}\n' "$TEST_NOW" >"$test_dir/status/github.json"
run 'old cache format' '["正常です: Claude OpenAI","確認できません: GitHub"]'

echo 'status-open tests passed'

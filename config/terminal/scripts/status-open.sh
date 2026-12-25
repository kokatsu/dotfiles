#!/usr/bin/env bash
# 異常のあるサービスの Statuspage をブラウザで開く
#
# status-watch が書くキャッシュを読み、正常でないサービスだけを開く。ステータス
# バーのアイコンが色付いたときに「何が起きているか」を確認する動線なので、fzf で
# 選ばせず該当するものを直接開く。すべて正常なら通知だけ出して何も開かない。
# キャッシュの欠損、読み取り失敗、期限切れは確認不能とし、正常には数えない。
# 状態の判定と期限は status-watch が書き、ここでは期限と現在時刻を比べるだけにする。

set -euo pipefail

# shellcheck source=config/terminal/scripts/lib.sh
source "$(dirname "$0")/lib.sh"
status_dir=${STATUS_WATCH_STATUS_DIR:-$(status-dir status-watch)} || {
  notify "キャッシュディレクトリを解決できませんでした"
  exit 1
}

# キャッシュのファイル名|表示名|Statuspage の URL
services=(
  "status.json|Claude|https://status.claude.com/"
  "openai.json|OpenAI|https://status.openai.com/"
  "github.json|GitHub|https://www.githubstatus.com/"
)

now=$(date +%s)
opened=()
failed=()
healthy=()
unknown=()

for entry in "${services[@]}"; do
  IFS='|' read -r file label url <<<"$entry"
  path="$status_dir/$file"

  # 期限を表す項目のない旧形式のキャッシュも、次の取得まで確認不能とする
  if ! state=$(jq -er --argjson now "$now" \
    'select(.state | type == "string") | select(.expires_at | type == "number" and . >= $now) | .state' \
    "$path" 2>/dev/null); then
    unknown+=("$label")
    continue
  fi

  if [[ $state == none ]]; then
    healthy+=("$label")
  elif open_url "$url"; then
    opened+=("$label")
  else
    failed+=("$label")
  fi
done

unknown_body=${unknown[*]:+"確認できません: ${unknown[*]}"}
if ((${#failed[@]} > 0)); then
  notify "Statuspage を開けませんでした: ${failed[*]}" "$unknown_body"
  exit 1
elif ((${#opened[@]} > 0)); then
  notify "Statuspage を開きました: ${opened[*]}" "$unknown_body"
elif ((${#healthy[@]} == 0)); then
  notify "状態を確認できません: ${unknown[*]}"
elif ((${#unknown[@]} > 0)); then
  notify "正常です: ${healthy[*]}" "$unknown_body"
else
  notify "${#services[@]} サービスすべて正常です"
fi

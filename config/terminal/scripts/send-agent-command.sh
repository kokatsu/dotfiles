#!/bin/bash
# 起動元ペインのエージェントに、会話のリセット (new) または終了 (quit) の
# スラッシュコマンドを送る。名前がエージェントごとに違うため送信時に振り分ける。
# Claude Code の /clear は、書きかけを残したまま実行できるキーで送る
#
# Usage: send-agent-command.sh <new|quit>

set -euo pipefail

active_pane_id=${REX_ORIGIN_BLOCK:-${HERDR_ACTIVE_PANE_ID:?HERDR_ACTIVE_PANE_ID is not set}}
# shellcheck source=config/terminal/scripts/lib.sh
source "$(dirname "$0")/lib.sh"

agent=$(pane_agent "$active_pane_id") || agent=""
if [[ -z "$agent" ]]; then
  notify "エージェントのペインではありません"
  exit 0
fi
key='' command=''
case "$agent:${1:?usage: send-agent-command.sh <new|quit>}" in
claude:new) key=$claude_clear_key ;;
pi:new) command=/new ;;
pi:quit) command=/quit ;;
*:new) command=/clear ;;
*:quit) command=/exit ;;
*)
  notify "未知の操作です: $1"
  exit 1
  ;;
esac

ensure_agent_ready "$active_pane_id" "$agent" || exit 1
if [[ -n "$key" ]]; then
  pane_send_key "$active_pane_id" "$key"
else
  agent_prompt "$active_pane_id" "$command"
fi

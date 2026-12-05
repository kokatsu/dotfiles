#!/bin/bash
# Herdr / Rex のポップアップで開いた Yazi から、引数のパスを起動元ペインへ送信する。
# Yazi の shell は Yazi 側の cwd で動くため、起動元ペインの cwd へ戻ってから
# 相対パスを作る。Rex では rex/init.lua の popup が REX_ORIGIN_* を渡す

set -euo pipefail

# shellcheck source=.config/herdr/scripts/lib.sh
source "$(dirname "$0")/lib.sh"

if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
  cd "${REX_ORIGIN_CWD:?REX_ORIGIN_CWD is not set}"
  # Rex は pane のエージェントを持たないため、前面のプロセス名で判定する
  agent=$(rex block call process -b "$REX_ORIGIN_BLOCK" | jq -r '.foreground.name // ""') || agent=""
  payload=$(printf '%s\n' "$@" | format_paths "$agent")
  [[ -n "$payload" ]] || exit 0
  exec rex send -b "$REX_ORIGIN_BLOCK" -- "$payload"
fi

active_pane_id=${HERDR_ACTIVE_PANE_ID:?HERDR_ACTIVE_PANE_ID is not set}

cd "${HERDR_ACTIVE_PANE_CWD:?HERDR_ACTIVE_PANE_CWD is not set}"

printf '%s\n' "$@" | send_paths "$active_pane_id"

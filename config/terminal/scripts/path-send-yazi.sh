#!/bin/bash
# Herdr / Rex のポップアップで開いた Yazi から、引数のパスを起動元ペインへ送信する。
# Yazi の shell は Yazi 側の cwd で動くため、起動元ペインの cwd へ戻ってから
# 相対パスを作る

set -euo pipefail

# shellcheck source=config/terminal/scripts/lib.sh
source "$(dirname "$0")/lib.sh"

active_pane_id=${REX_ORIGIN_BLOCK:-${HERDR_ACTIVE_PANE_ID:?HERDR_ACTIVE_PANE_ID is not set}}

cd "${REX_ORIGIN_CWD:-${HERDR_ACTIVE_PANE_CWD:?HERDR_ACTIVE_PANE_CWD is not set}}"

printf '%s\n' "$@" | send_paths "$active_pane_id"

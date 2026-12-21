#!/bin/bash
# Herdr / Rex のポップアップで開いた Yazi から、引数のパスを起動元ペインへ送信する。
# Yazi の shell は Yazi 側の cwd で動くため、起動元ペインの cwd へ戻ってから
# 相対パスを作る

set -euo pipefail

# shellcheck source=config/terminal/scripts/lib.sh
source "$(dirname "$0")/lib.sh"

active_pane_id=$(origin_pane)

cd_origin

printf '%s\n' "$@" | send_paths "$active_pane_id"

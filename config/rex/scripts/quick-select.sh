#!/bin/bash
# Rex の Ctrl+Shift+Q / Ctrl+Shift+R: WezTerm の QuickSelect の代わりに、起動元の画面から
# URL、パス、ハッシュなど (--resume なら Claude Code / Codex の再開コマンド) を選んでコピーする。
# Rex には画面上の文字列にラベルを付ける機能がないので、画面を取り出して fzf で選ぶ

set -euo pipefail

active_pane_id=${REX_ORIGIN_BLOCK:?REX_ORIGIN_BLOCK is not set}
# shellcheck source=config/terminal/scripts/lib.sh
source "$(dirname "$0")/../../terminal/scripts/lib.sh"

if [[ ${1:-} == --resume ]]; then
  # config/wezterm/keybinds.lua の Ctrl+Shift+R と同じ形
  pattern='(?:(?:nono|dc)-agent(?: [^ ]+)*? )?(?:claude --resume|codex resume) [0-9a-f-]{36}'
else
  # URL は ASCII に限り、続く日本語の文を含めない
  pattern='https?://[\x21\x23-\x26\x28\x2a-\x3b\x3d\x3f-\x5c\x5e\x5f\x61-\x7e]+'
  pattern+='|\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b'
  # 先頭が /、./、../、~/ のパスと、src/main.rs のように / を含む相対パス
  pattern+='|(?<![\w/.~-])(?:(?:~|\.{1,2})?/[\w.@%+~-]+|[\w.@%+~-]+/[\w.@%+~-]+)(?:/[\w.@%+~-]+)*(?::\d+(?::\d+)?)?'
  pattern+='|\b\d{1,3}(?:\.\d{1,3}){3}\b'
  pattern+='|\b[0-9a-f]{7,40}\b'
fi

if ! screen=$(pane_read "$active_pane_id"); then
  notify "ペインの読み取りに失敗しました"
  exit 1
fi

# 新しい (画面の下にある) ものほど上に、重複は新しい方だけを残す。
# 文末の句読点は候補に含めないが、/tmp/dir/.. の末尾はパスの一部なので残す
candidates=$(PATTERN=$pattern perl -CSD -ne 'while (/$ENV{PATTERN}/g) { my $c = $&; $c =~ s/[.,;:!?]+$// unless $c =~ m{/\.\.?$}; push @m, $c } END { my %seen; print "$_\n" for grep { !$seen{$_}++ } reverse @m }' <<<"$screen")
if [[ -z $candidates ]]; then
  notify "コピーできる候補がありません"
  exit 0
fi

choice=$(fzf --no-sort --layout=reverse --prompt='copy> ' <<<"$candidates") || exit 0
printf '%s' "$choice" | copy_to_clipboard

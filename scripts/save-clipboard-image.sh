#!/usr/bin/env bash
set -euo pipefail

directory="$(git rev-parse --show-toplevel)/.kokatsu/clipboard"
mkdir -p "$directory"

image=$(mktemp --suffix=.png "$directory/$(date +%Y%m%d-%H%M%S)-XXXXXX")
trap 'rm -f "$image"' ERR
if [[ $(uname -s) == Darwin ]]; then
  # クリップボードに画像がなければ PNG への変換で失敗する
  osascript -e 'on run argv' \
    -e 'set f to open for access POSIX file (item 1 of argv) with write permission' \
    -e 'try' -e 'write (the clipboard as «class PNGf») to f' \
    -e 'on error e number n' -e 'close access f' -e 'error e number n' -e 'end try' \
    -e 'close access f' -e 'end run' "$image" >/dev/null
else
  # WSLg は Windows でコピーした画像を Wayland 側に image/bmp でしか渡さない
  wl-paste --type image/bmp | magick bmp:- "png:$image"
fi
printf '%s\n' "$image"

#!/usr/bin/env bash
# Status line: cc-statusline, with the Fable weekly row that the fable-usage
# mod caches appended to its last row. Before the first response cc-statusline
# prints no rate-limit row, so the Fable row goes on a row of its own.
set -u

line=$(CC_STATUSLINE_SHOW_COST=0 cc-statusline)
# cc-statusline's separator color, and the fable-usage mod's line file, for the same theme
theme=${CC_STATUSLINE_THEME:-}
case $theme in
catppuccin-latte) dim='38;2;156;160;176' ;;
catppuccin-frappe) dim='38;2;115;121;148' ;;
catppuccin-macchiato) dim='38;2;110;115;141' ;;
catppuccin-mocha) dim='38;2;108;112;134' ;;
*) dim='2' theme=default ;;
esac
{ fable=$(<"${XDG_CACHE_HOME:-$HOME/.cache}/claude-fable-usage.$theme"); } 2>/dev/null

printf '%s' "$line"
if [[ -n $fable ]]; then
  if [[ $line == *$'\n'* ]]; then
    printf ' \033[%sm|\033[0m %s' "$dim" "$fable"
  else
    printf '\n%s' "$fable"
  fi
fi
# Herdr shows today's cost once for the window in its tab bar (programs/herdr.nix). Rex has no
# such place, so a Rex pane outside Herdr adds it as the last row. With empty input cc-statusline
# prints only that row; asking for it in the first call would leave the Fable row nothing to tell
# the rate-limit row from
if [[ -n ${REX_BLOCK:-} && -z ${HERDR_PANE_ID:-} && ${CC_STATUSLINE_SHOW_COST-} != 0 ]]; then
  printf '\n%s' "$(cc-statusline </dev/null)"
fi
echo

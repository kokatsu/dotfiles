#!/usr/bin/env bash
# Status line: cc-statusline, with the Fable weekly row that the fable-usage
# mod caches appended to its last row. Before the first response cc-statusline
# prints no rate-limit row, so the Fable row goes on a row of its own.
set -u

line=$(CC_STATUSLINE_SHOW_COST=0 cc-statusline)
# cc-statusline's separator color, and the fable-usage mod's line file, for its default theme
dim='2'
fable=$(cat "${XDG_CACHE_HOME:-$HOME/.cache}/claude-fable-usage.default" 2>/dev/null)

printf '%s' "$line"
if [[ -n $fable ]]; then
  if [[ $line == *$'\n'* ]]; then
    printf ' \033[%sm|\033[0m %s' "$dim" "$fable"
  else
    printf '\n%s' "$fable"
  fi
fi
echo

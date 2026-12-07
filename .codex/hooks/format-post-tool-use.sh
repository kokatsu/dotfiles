#!/usr/bin/env bash
set -euo pipefail

input=$(cat)

json_paths=$(printf '%s' "$input" | jq -r '.tool_input.file_path // empty' 2>/dev/null || true)
command=$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null || true)

patch_paths=$(
  printf '%s\n' "$command" | sed -n \
    -e 's/^\*\*\* Add File: //p' \
    -e 's/^\*\*\* Update File: //p' \
    -e 's/^\*\*\* Move to: //p'
)

format_file() {
  local file="$1"
  [ -f "$file" ] || return 0

  case "/$file" in
  *.nix)
    alejandra -q "$file"
    ;;
  *.lua)
    stylua "$file"
    ;;
  */.config/zeno/config.ts | */scripts/fetch-deno-deps.ts | */tests/test-zeno.ts)
    deno fmt --single-quote "$file"
    ;;
  *.ts | *.tsx | *.js | *.json | *.jsonc)
    biome check --write --no-errors-on-unmatched "$file"
    ;;
  *.yaml | *.yml)
    yamlfmt "$file"
    ;;
  esac
}

failures=''
while IFS= read -r file; do
  if ! output=$(format_file "$file" 2>&1); then
    failures+="$file: $output
"
  fi
done < <({
  printf '%s\n' "$json_paths"
  printf '%s\n' "$patch_paths"
} | sed '/^$/d' | sort -u)

if [[ -n $failures ]]; then
  jq -n --arg message "Auto-format failed:
$failures" '{systemMessage: $message}'
fi

exit 0

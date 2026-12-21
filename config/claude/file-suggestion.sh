#!/usr/bin/env bash
set -euo pipefail

query=$(jq -r '.query // empty')

[[ -z "$query" ]] && exit 0

cd "${CLAUDE_PROJECT_DIR:-.}"

# --no-ignore-vcs lets gitignored entries (e.g. .local/) surface; --exclude still suppresses noisy dirs.
# --full-path is added per-branch — branch 2 (`<dir>/<query>`) must NOT use --full-path because
# fd resolves the search root to its absolute path before matching, so e.g. `me` in `.kokatsu`
# would match the leading `/home/...` prefix and surface unrelated entries.
fd_opts=(
  --fixed-strings --hidden --no-ignore-vcs --color never
  --exclude={.git,node_modules,dist,build,.next,coverage,vendor,__pycache__,.cache,target}
)

# Rank: prefix match on relative path > substring; then dir > file; then shallow > deep.
rank() {
  local type
  for type in d f; do
    fd --type "$type" "${fd_opts[@]}" "$@" 2>/dev/null |
      awk -v q="$query" -v t="$type" -F/ '{printf "%d\t%s\t%d\t%s\n", index($0, q) != 1, t, NF, $0}'
  done | sort -t$'\t' -k1,1n -k2,2 -k3,3n | head -15 | cut -f4- || true
}

if [[ -d "$query" ]]; then
  # Empty pattern lists every entry under the search path regardless of name.
  rank --max-depth 1 --max-results 15 '' "$query"
elif [[ "$query" == */* ]] && [[ -d "$(dirname "$query")" ]]; then
  # Partial path with existing parent (e.g. ../dotfiles/.con, src/comp).
  rank "$(basename "$query")" "$(dirname "$query")"
else
  # --full-path matches the query against the full relative path so e.g. `src/comp` still works when branch 2 misses.
  rank --full-path --strip-cwd-prefix "$query"
fi

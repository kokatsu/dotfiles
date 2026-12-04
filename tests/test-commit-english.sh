#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0

check() {
  local want=$1 msg=$2 rc=0
  printf '%s\n\n# git のコメント行は数えない\n' "$msg" >"$work/msg"
  bash "$repo_root/scripts/check-commit-english.sh" "$work/msg" 2>/dev/null || rc=$?
  if [[ $rc == "$want" ]]; then
    printf '  PASS exit %s: %s\n' "$rc" "$msg"
  else
    printf '  FAIL want %s got %s: %s\n' "$want" "$rc" "$msg" >&2
    fail=1
  fi
}

check 0 'feat: add bottom'
check 0 'fix(ai-writing): flag commas after を and に'
# shellcheck disable=SC2016
check 0 'feat(textlint): ban `**用語**: 説明` term lists'
check 1 'feat: 追加した'
check 1 'feat(nvim): bottom を追加して設定を整理する'
check 1 'docs: README を更新'
check 0 'fix: support 「日本語の句読点」'
check 1 $'fix: update the configuration\n\n設定を更新\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'
check 1 $'fix: update settings\n\nUpdate settings.\nNote: 設定を更新'
check 1 $'fix: update settings\n\nUpdate settings.\nNote: 設定を更新\n\nNote: 設定を更新'
check 0 $'feat: add bottom\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'
exit "$fail"

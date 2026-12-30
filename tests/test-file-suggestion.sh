#!/usr/bin/env bash
set -euo pipefail

# fd は見つけた順に返すので、並べ替える前に打ち切ると、フォルダーの先頭の名前が候補から抜ける。

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/test-lib.sh
source "$repo_root/tests/test-lib.sh"
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

mkdir -p "$test_dir/src/sub"
touch "$test_dir/src/"{01..40}

# 補完は dev shell の外で動くので、gawk ではなく OS の awk で確かめる
expect_eq 'the first 15 entries of a folder' \
  "$(printf '%s\n' src/sub/ src/{01..14})" \
  "$(CLAUDE_PROJECT_DIR=$test_dir PATH=/usr/bin:$PATH bash "$repo_root/config/claude/file-suggestion.sh" <<<'{"query":"src/"}')"
echo 'file-suggestion tests passed'

#!/usr/bin/env bash
set -euo pipefail

# Codex が登録する `agent-guard codex` の入口を検証する。判定そのものは
# tools/agent-hooks/agent-guard の go test が、Claude Code 側の `banned` の入口は
# tests/test-banned-commands.sh が見る。
repo_root=$(git rev-parse --show-toplevel)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
guard="$work/agent-guard"
(cd "$repo_root/tools/agent-hooks/agent-guard" && go build -o "$guard" .)

guard_status() {
  local status
  set +e
  printf '%s' "$1" | "$guard" codex >/dev/null 2>&1
  status=$?
  set -e
  printf '%s' "$status"
}

bash_payload() {
  jq -cn --arg command "$1" '{tool_name: "Bash", tool_input: {command: $command}}'
}

expect_status() {
  local want=$1 label=$2 payload=$3 got
  got=$(guard_status "$payload")
  if [[ $got != "$want" ]]; then
    printf 'expected status %s (%s), got %s\n' "$want" "$label" "$got" >&2
    return 1
  fi
}

blocked_commands=(
  'herdr agent prompt w1:p1 test'
  'rm -rf build'
  'git reset --hard HEAD~1'
  'git push --force origin main'
  'grep -r foo . && rm x'
  'echo "unterminated'
  'gh api repos/o/r'
  'doas gh api repos/o/r'
)

allowed_commands=(
  'herdr agent list'
  'grep -r foo .'
  'gomi build'
  'gh api -X GET repos/o/r'
  'echo "run gh api later"'
)

for command_text in "${blocked_commands[@]}"; do
  expect_status 2 "$command_text" "$(bash_payload "$command_text")"
done

for command_text in "${allowed_commands[@]}"; do
  expect_status 0 "$command_text" "$(bash_payload "$command_text")"
done

# apply_patch は見出しのパスが /nix/store へ解決されるときだけ止める。相対パスは
# payload の cwd の下で解く。
ln -s /nix/store/zzzz-nonexistent "$work/storelink"
ln -s /nix/store "$work/storedir"
mkdir "$work/repo"
patch_payload() {
  jq -cn --arg patch "$1" --arg cwd "$2" '{tool_name: "apply_patch", cwd: $cwd, tool_input: {command: $patch}}'
}
expect_status 2 'apply_patch updating a store link' "$(patch_payload $'*** Begin Patch\n*** Update File: '"$work"$'/storelink\n@@\n-a\n+b\n*** End Patch' /)"
expect_status 2 'apply_patch with a relative store path' "$(patch_payload $'*** Begin Patch\n*** Add File: storedir/new.txt\n+x\n*** End Patch' "$work")"
expect_status 2 'apply_patch moving into the store' "$(patch_payload $'*** Begin Patch\n*** Update File: repo/a.txt\n*** Move to: storelink\n@@\n-a\n+b\n*** End Patch' "$work")"
expect_status 0 'apply_patch inside the repository' "$(patch_payload $'*** Begin Patch\n*** Add File: repo/new.txt\n+x\n*** End Patch' "$work")"
expect_status 2 'apply_patch without a patch' '{"tool_name":"apply_patch","tool_input":{}}'

# Bash と apply_patch 以外は素通しし、Bash なのにコマンドを読めない入力と
# tool_name のない入力は判定に届かないのでブロックする。
expect_status 0 'apply_patch without headers' '{"tool_name":"apply_patch","tool_input":{"command":"rm -rf build"}}'
expect_status 0 'other tool' '{"tool_name":"WebSearch","tool_input":{"command":"rm -rf build"}}'
expect_status 2 'Bash without command' '{"tool_name":"Bash","tool_input":{}}'
expect_status 2 'Bash with null command' '{"tool_name":"Bash","tool_input":{"command":null}}'
expect_status 2 'Bash with non-string command' '{"tool_name":"Bash","tool_input":{"command":42}}'
expect_status 2 'missing tool_name' '{"tool_input":{"command":"ls"}}'
expect_status 2 'non-string tool_name' '{"tool_name":42,"tool_input":{"command":"ls"}}'
expect_status 2 'malformed payload' '{'

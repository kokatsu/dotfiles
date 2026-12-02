#!/usr/bin/env bash
set -eEuo pipefail
trap 'printf "line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

repo_root=$(git rev-parse --show-toplevel)
dc_agent="$repo_root/bin/dc-agent"
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
mkdir -p "$test_dir/bin"
export TEST_DIR="$test_dir"

# 呼び出しを 1 行 1 コマンドで calls に記録する。devcontainer は受け取った HERDR_AGENT を
# 先頭に付け、DEVCONTAINER_STATUS で終了する
cat >"$test_dir/bin/herdr" <<'EOF'
#!/usr/bin/env bash
printf 'herdr %s\n' "$*" | sed -E 's/path_picker_session=[0-9a-f]{32}/path_picker_session=TOKEN/; s/dc_agent_pid=[0-9]+/dc_agent_pid=PID/' >>"$TEST_DIR/calls"
exit "${HERDR_STATUS:-0}"
EOF
cat >"$test_dir/bin/devcontainer" <<'EOF'
#!/usr/bin/env bash
if [[ ${4:-} == bash ]]; then
  [[ $* == 'exec --workspace-folder . bash -c '* && $6 && $7 == dc-agent-session && $8 =~ ^[0-9a-f]{32}$ ]] || exit 9
  launcher=$6
  token=$8
  shift 8
  printf '%s\n' "HERDR_AGENT=$HERDR_AGENT devcontainer exec --workspace-folder . launch $*" >>"$TEST_DIR/calls"
  bash -c "$launcher" dc-agent-session "$token" "$@"
  status=$?
  [[ ! -e /tmp/herdr-path-picker-$token ]] || exit 9
  exit "$status"
fi
echo "HERDR_AGENT=$HERDR_AGENT devcontainer $*" >>"$TEST_DIR/calls"
exit "${DEVCONTAINER_STATUS:-0}"
EOF
cat >"$test_dir/bin/claude" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ $1 == --plugin-dir && $3 == --dangerously-skip-permissions && $# == 3 ]]
plugin=$2
jq -e '.name == "herdr-path-picker"' "$plugin/.claude-plugin/plugin.json" >/dev/null
export CLAUDE_PLUGIN_ROOT=$plugin
hook=$(jq -er '.hooks.SessionStart[0].hooks[0].command' "$plugin/hooks/hooks.json")
for id in first next; do
  jq -cn --arg path "/$id.jsonl" '{transcript_path: $path}' | bash -c "$hook"
  [[ $(<"$DOTFILES_HERDR_SESSION_DIR/session") == "/$id.jsonl" ]]
done
exit "${DEVCONTAINER_STATUS:-0}"
EOF
cat >"$test_dir/bin/pi" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ $1 == --extension && $3 == '--resume' && $4 == 'a b' && $# == 4 ]]
node --input-type=module - "$2" <<'JS'
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const { default: register } = await import(pathToFileURL(process.argv[2]));
let onStart;
register({ on(event, handler) {
  assert.equal(event, "session_start");
  onStart = handler;
} });
const ref = join(process.env.DOTFILES_HERDR_SESSION_DIR, "session");
for (const file of ["/first.jsonl", "/resumed session.jsonl", undefined]) {
  onStart({}, { sessionManager: { getSessionFile: () => file } });
  if (file) {
    assert.equal(readFileSync(ref, "utf8"), file + "\n");
  } else {
    assert.ok(!existsSync(ref));
  }
}
JS
EOF
chmod +x "$test_dir/bin/"*
export PATH="$test_dir/bin:$PATH"

# run <期待する終了コード> [dc-agent の引数...]。期待する calls は stdin から受け取る
run() {
  local want=$1 got=0 expected
  shift
  expected=$(cat)
  : >"$test_dir/calls"
  "$dc_agent" "$@" || got=$?
  if ((got != want)); then
    printf 'dc-agent %s: exit %s, want %s\n' "$*" "$got" "$want" >&2
    exit 1
  fi
  if [[ $(<"$test_dir/calls") != "$expected" ]]; then
    printf 'dc-agent %s: unexpected calls\n--- expected\n%s\n--- actual\n%s\n' \
      "$*" "$expected" "$(<"$test_dir/calls")" >&2
    exit 1
  fi
}

export HERDR_PANE_ID=p1

DEVCONTAINER_STATUS=7 run 7 claude --dangerously-skip-permissions <<'EOF'
herdr pane report-metadata p1 --source devcontainer --display-agent   claude --token dc_agent_pid=PID --token path_picker_session=TOKEN
HERDR_AGENT=claude devcontainer exec --workspace-folder . launch claude --dangerously-skip-permissions
herdr pane report-metadata p1 --source devcontainer --clear-display-agent --clear-token dc_agent_pid --clear-token path_picker_session
EOF

run 0 pi --resume 'a b' <<'EOF'
herdr pane report-metadata p1 --source devcontainer --display-agent   pi --token dc_agent_pid=PID --token path_picker_session=TOKEN
HERDR_AGENT=pi devcontainer exec --workspace-folder . launch pi --resume a b
herdr pane report-metadata p1 --source devcontainer --clear-display-agent --clear-token dc_agent_pid --clear-token path_picker_session
EOF

HERDR_STATUS=1 run 0 codex <<'EOF'
herdr pane report-metadata p1 --source devcontainer --display-agent   codex --token dc_agent_pid=PID
HERDR_AGENT=codex devcontainer exec --workspace-folder . codex
herdr pane report-metadata p1 --source devcontainer --clear-display-agent --clear-token dc_agent_pid
EOF

unset HERDR_PANE_ID
run 0 claude <<'EOF'
HERDR_AGENT=claude devcontainer exec --workspace-folder . claude
EOF

run 2 </dev/null

echo "dc-agent: ok"

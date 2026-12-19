#!/usr/bin/env bash
set -eEuo pipefail
trap 'printf "line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

repo_root=$(git rev-parse --show-toplevel)
dc_agent="$repo_root/pkgs/dc-agent/dc-agent"
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
mkdir -p "$test_dir/bin"
export TEST_DIR="$test_dir" CLAUDE_CONFIG_DIR="$test_dir/claude" CODEX_HOME="$test_dir/codex"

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
  [[ $* == 'exec --workspace-folder . bash -c '* && $6 && $7 == dc-agent-session && $8 =~ ^([0-9a-f]{32})?$ ]] || exit 9
  launcher=$6
  token=$8
  terminal=$9
  shift 9
  printf '%s\n' "HERDR_AGENT=$HERDR_AGENT devcontainer exec --workspace-folder . launch $*" >>"$TEST_DIR/calls"
  unset HERDR_PANE_ID
  bash -c "$launcher" dc-agent-session "$token" "$terminal" "$@"
  status=$?
  [[ -z $token || ! -e /tmp/herdr-path-picker-$token ]] || exit 9
  exit "$status"
fi
echo "HERDR_AGENT=$HERDR_AGENT devcontainer $*" >>"$TEST_DIR/calls"
exit "${DEVCONTAINER_STATUS:-0}"
EOF
cat >"$test_dir/bin/claude" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ $1 == --plugin-dir ]]
plugin=$2
shift 2
printf '%s\n' "$@" >"$TEST_DIR/agent-args"
jq -e '.name == "herdr-path-picker"' "$plugin/.claude-plugin/plugin.json" >/dev/null
export CLAUDE_PLUGIN_ROOT=$plugin
hook=$(jq -er '.hooks.SessionStart[0].hooks[0].command' "$plugin/hooks/hooks.json")
for id in first next; do
  jq -cn --arg path "/$id.jsonl" '{transcript_path: $path}' | bash -c "$hook"
  [[ $(<"$DOTFILES_HERDR_SESSION_DIR/session") == "/$id.jsonl" ]]
done
# サブエージェントはメインのセッションを置き換えない
jq -cn '{agent_id: "a", transcript_path: "/sub.jsonl"}' | bash -c "$hook"
[[ $(<"$DOTFILES_HERDR_SESSION_DIR/session") == /next.jsonl ]]
[[ -z ${TRANSCRIPT:-} ]] || jq -cn --arg path "$TRANSCRIPT" '{transcript_path: $path}' | bash -c "$hook"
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
cat >"$test_dir/bin/codex" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${TERM_PROGRAM-}" >"$TEST_DIR/term-program"
printf '%s\n' "$@" >"$TEST_DIR/agent-args"
eval "${DURING:-}"
exit "${DEVCONTAINER_STATUS:-0}"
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
HERDR_AGENT=codex devcontainer exec --workspace-folder . launch codex
herdr pane report-metadata p1 --source devcontainer --clear-display-agent --clear-token dc_agent_pid
EOF
[[ $(<"$test_dir/term-program") == WezTerm ]]

TERM_PROGRAM=original "$dc_agent" codex exec 'test'
[[ $(<"$test_dir/term-program") == original ]]
TERM_PROGRAM=original "$dc_agent" codex --profile work exec resume main-id
[[ $(<"$test_dir/term-program") == original ]]
[[ $(tr '\n' ' ' <"$test_dir/agent-args") == "--profile work exec resume main-id " ]]

unset HERDR_PANE_ID
TERM_PROGRAM=original "$dc_agent" codex
[[ $(<"$test_dir/term-program") == original ]]

run 0 claude <<'EOF'
HERDR_AGENT=claude devcontainer exec --workspace-folder . launch claude
EOF

# 再開はコンテナ (Linux) の中で動き、pty を用意する script -qec も util-linux の書き方
if [[ $(uname) != Linux ]]; then
  echo "dc-agent: ok (resume skipped)"
  exit 0
fi

# 端末に出すときだけ再開コマンドを出すので、pty の中で動かす。
# script は $SHELL で起動するので、PATH を設定し直さない bash にする
run_tty() {
  SHELL=$(command -v bash) script -qec "$(printf '%q ' "$dc_agent" "$@")" /dev/null </dev/null |
    tr -d '\r' >"$test_dir/out"
}
mkdir -p "$CLAUDE_CONFIG_DIR/projects/p" "$CODEX_HOME/sessions/2026/12/11"
claude_id=11111111-2222-3333-4444-555555555555
claude_transcript=$CLAUDE_CONFIG_DIR/projects/p/$claude_id.jsonl
cat >"$claude_transcript" <<'EOF'
{"type":"api-request","querySource":"repl_main_thread","params":{"model":"claude-a","output_config":{"effort":"high"}}}
EOF
codex_rollout=$CODEX_HOME/sessions/2026/12/11/rollout-2026-12-11T00-00-00-main-id.jsonl
cat >"$codex_rollout" <<'EOF'
{"type":"session_meta","payload":{"id":"main-id","source":"cli"}}
{"type":"turn_context","payload":{"model":"gpt-a","effort":"xhigh"}}
EOF
sub_rollout=${codex_rollout/main-id/sub-id}
sed 's/"cli"/{"subagent":"review"}/; s/main-id/sub-id/' "$codex_rollout" >"$sub_rollout"

# Claude Code の再開では model と effort を補う
TRANSCRIPT=$claude_transcript run_tty claude
grep -Fxq "再開: dc-agent claude --resume $claude_id" "$test_dir/out"
run_tty claude --resume "$claude_id" -- prompt
[[ $(tr '\n' ' ' <"$test_dir/agent-args") == "--resume $claude_id --model claude-a --effort high -- prompt " ]]
TRANSCRIPT=$claude_transcript run_tty claude -p
[[ ! -s $test_dir/out ]]

# Codex は hooks.json のフックが記録する。サブエージェントの記録は選ばない
# shellcheck disable=SC2016
record='printf "%s\n" "$@" >>"$DOTFILES_CODEX_SESSION_REF"'
DURING="set -- '$codex_rollout' '$sub_rollout'; $record" run_tty codex --dangerously-bypass-approvals-and-sandbox resume main-id
grep -Fxq '再開: dc-agent codex resume main-id' "$test_dir/out"
[[ $(tr '\n' ' ' <"$test_dir/agent-args") == "--no-daemon --dangerously-bypass-approvals-and-sandbox resume main-id " ]]
run_tty codex --profile work resume main-id -m other -- prompt
[[ $(tr '\n' ' ' <"$test_dir/agent-args") == "--no-daemon --profile work resume main-id -m other -- prompt " ]]
# フックが無いか承認されていなければ記録されず、何も出さない
run_tty codex
[[ ! -s $test_dir/out ]]
run_tty codex exec resume main-id
[[ $(tr '\n' ' ' <"$test_dir/agent-args") == "exec resume main-id " ]]
# 接続先を自分で選んでいれば --no-daemon を足さない
run_tty codex --remote ws://x
[[ $(tr '\n' ' ' <"$test_dir/agent-args") == "--remote ws://x " ]]
run_tty codex --no-daemon
[[ $(tr '\n' ' ' <"$test_dir/agent-args") == "--no-daemon " ]]

run 2 </dev/null

echo "dc-agent: ok"

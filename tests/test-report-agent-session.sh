#!/usr/bin/env bash
# Run the SessionStart hook with the files Home Manager places beside it and
# check what reaches the Herdr socket.
set -eEuo pipefail
trap 'printf "line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

repo_root=$(git rev-parse --show-toplevel)
test_dir=$(mktemp -d)
server=
trap '[[ -z $server ]] || kill "$server"; rm -rf -- "$test_dir"' EXIT
mkdir "$test_dir/hooks" "$test_dir/no-ps" "$test_dir/project"

cp -- "$repo_root/config/herdr/hooks/report-agent-session.sh" "$test_dir/hooks/"
for agent in claude codex; do
  path=$(nix eval --raw --no-update-lock-file \
    "$repo_root#homes.ci.config.home.file.\".config/herdr/hooks/herdr-agent-state-$agent.sh\".source")
  cp -- "$path" "$test_dir/hooks/herdr-agent-state-$agent.sh"
done

cat >"$test_dir/server.py" <<'PY'
import socket, sys
server = socket.socket(socket.AF_UNIX)
server.bind(sys.argv[1])
server.listen()
while True:
    client, _ = server.accept()
    with open(sys.argv[2], "ab") as record:
        record.write(client.recv(65536))
    client.sendall(b"{}\n")
    client.close()
PY
record=$test_dir/record
python3 -I "$test_dir/server.py" "$test_dir/socket" "$record" &
server=$!
for _ in {1..100}; do
  [[ -S $test_dir/socket ]] && break
  sleep 0.05
done

printf '#!/bin/sh\nexit 1\n' >"$test_dir/no-ps/ps"
chmod +x "$test_dir/no-ps/ps"
# A project module with the name of one the hook imports.
echo 'raise SystemExit("imported from the project")' >"$test_dir/project/json.py"
# Run as `codex app-server`, with one more shell between it and the hook.
# shellcheck disable=SC2016
echo 'bash -c '\''bash "$1" session codex; exit'\'' _ "$1"' >"$test_dir/project/app-server"
cd "$test_dir/project"

export HERDR_ENV=1 HERDR_PANE_ID=p1 HERDR_SOCKET_PATH="$test_dir/socket"
unset CODEX_THREAD_ID CURSOR_VERSION
hook=$test_dir/hooks/report-agent-session.sh
claude_payload='{"session_id":"s 1","hook_event_name":"SessionStart","transcript_path":"/t.jsonl","source":"startup"}'
codex_payload='{"session_id":"s2","hook_event_name":"SessionStart","transcript_path":"/r.jsonl","source":"resume"}'

# expect <name> <expected params, empty for no report> <payload> <command>...
expect() {
  local name=$1 want=$2 input=$3 out got
  shift 3
  : >"$record"
  out=$("$@" 2>&1 <<<"$input")
  got=$(jq -cS '.params | del(.seq)' "$record")
  if [[ -n $out || $got != "$want" ]]; then
    printf '%s: output %q\n   got %s\n  want %s\n' "$name" "$out" "$got" "$want" >&2
    return 1
  fi
}

expect claude '{"agent":"claude","agent_session_id":"s 1","agent_session_path":"/t.jsonl","pane_id":"p1","session_start_source":"startup","source":"herdr:claude"}' \
  "$claude_payload" bash "$hook" session claude
# The parent only mentions the daemon in its arguments.
# shellcheck disable=SC2016
expect codex '{"agent":"codex","agent_session_id":"s2","pane_id":"p1","session_start_source":"resume","source":"herdr:codex"}' \
  "$codex_payload" bash -c 'bash "$1" session codex; exit' 'codex app-server' "$hook"
# shellcheck disable=SC2016
expect 'codex in the shared daemon' '' "$codex_payload" bash -c 'exec -a codex bash app-server "$1"' _ "$hook"
# shellcheck disable=SC2016
expect 'codex in a daemon started with options' '' "$codex_payload" \
  bash -c 'exec -a codex bash -O extglob app-server "$1"' _ "$hook"
expect 'codex without ps' '' "$codex_payload" env PATH="$test_dir/no-ps:$PATH" bash "$hook" session codex
expect 'outside Herdr' '' "$claude_payload" env -u HERDR_ENV bash "$hook" session claude
rm -f -- "$test_dir/hooks/herdr-agent-state-claude.sh"
expect 'official hook missing' '' "$claude_payload" bash "$hook" session claude

echo "report-agent-session: all checks passed"

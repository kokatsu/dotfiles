#!/usr/bin/env bash
set -eEuo pipefail

# Assertions here are bare [[ ]], grep and jq -e, so an unexpected failure exits
# silently and a CI log shows only the exit code. Name the line that died instead.
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"
trap 'report_failure "$LINENO"' ERR

repo_root=$(git rev-parse --show-toplevel)
wrapper="$repo_root/.config/claude/skills/herdr-peer/scripts/herdr-peer"
tmp_base=$(cd -P "${TMPDIR:-/tmp}" && pwd)
test_dir=$(mktemp -d "$tmp_base/herdr-peer-test.XXXXXX")

cleanup() {
  case ${test_dir:-} in
  "$tmp_base"/herdr-peer-test.*)
    [[ -d $test_dir ]] && rm -rf -- "$test_dir"
    ;;
  esac
}
trap cleanup EXIT HUP INT TERM

mkdir -p "$test_dir/bin"

cat >"$test_dir/bin/herdr" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

bump() {
  local file=$FAKE_STATE/$1 count=0

  [[ ! -f $file ]] || read -r count <"$file"
  count=$((count + 1))
  printf '%s\n' "$count" >"$file"
  printf '%s\n' "$count"
}

sent_already() {
  [[ -f $FAKE_STATE/prompt-count ]]
}

session_id() {
  case $FAKE_SCENARIO in
  stable | marker-ok | marker-busy | marker-second | marker-then-blocked | marker-sidebar | marker-suffix | marker-missing | marker-late | blocked-peer | read-fail | settle-reset | budget-spent | \
    prompt-stalled | prompt-timeout | prompt-error-other | prompt-error-garbage | kind-changed-after-send)
    printf '%s\n' '"stable-session"'
    ;;
  replaced-after-send)
    if sent_already; then
      printf '%s\n' '"changed-session"'
    else
      printf '%s\n' '"stable-session"'
    fi
    ;;
  cleared-after-send)
    if sent_already; then
      printf 'null\n'
    else
      printf '%s\n' '"stable-session"'
    fi
    ;;
  replaced) printf '%s\n' '"new-session"' ;;
  concurrent) printf '%s\n' '"concurrent-session"' ;;
  bootstrap)
    [[ -f $FAKE_STATE/session-created ]] && printf '%s\n' '"bootstrapped-session"' || printf 'null\n'
    ;;
  delayed-bootstrap)
    if [[ ! -f $FAKE_STATE/session-created ]]; then
      printf 'null\n'
    else
      count=$(bump get-count)
      if ((count >= 3)); then
        printf '%s\n' '"delayed-session"'
      else
        printf 'null\n'
      fi
    fi
    ;;
  no-session | uninitialized) printf 'null\n' ;;
  invalid-false) printf 'false\n' ;;
  invalid-empty) printf '%s\n' '""' ;;
  invalid-number) printf '42\n' ;;
  *) exit 70 ;;
  esac
}

# Status only starts moving once the prompt is out, so the pre-send readiness guard
# still sees a peer it is allowed to talk to.
agent_status_value() {
  local count
  case $FAKE_SCENARIO in
  blocked-peer)
    sent_already && printf 'blocked\n' || printf 'idle\n'
    ;;
  marker-late)
    if sent_already; then
      count=$(bump status-count)
      # Post-answer hook keeps the peer working for a while, so the settle loop
      # cannot start counting immediately.
      ((count > 4)) && printf 'idle\n' || printf 'working\n'
    else
      printf 'idle\n'
    fi
    ;;
  marker-then-blocked)
    [[ -f $FAKE_STATE/read-count ]] && printf 'blocked\n' || printf 'idle\n'
    ;;
  marker-busy)
    if sent_already; then
      bump status-count >/dev/null
      printf 'working\n'
    else
      printf 'idle\n'
    fi
    ;;
  settle-reset)
    if sent_already; then
      count=$(bump status-count)
      # Call 2 gives the settle loop a streak of one, call 3 knocks it back to
      # zero, and calls 4 and 5 rebuild it -- the reset path, not just a slow start.
      ((count == 3)) && printf 'working\n' || printf 'idle\n'
    else
      printf 'idle\n'
    fi
    ;;
  *) printf 'idle\n' ;;
  esac
}

agent_json() {
  local id status kind=codex
  id=$(session_id)
  status=$(agent_status_value)
  [[ $FAKE_SCENARIO != kind-changed-after-send ]] || ! sent_already || kind=claude
  jq -cn --argjson session_id "$id" --arg status "$status" --arg kind "$kind" --argjson cwd "${FAKE_CWD_JSON:-\"/repo\"}" '{
    pane_id: "peer-pane",
    tab_id: "tab-1",
    workspace_id: "workspace-1",
    agent: $kind,
    agent_status: $status,
    cwd: $cwd,
    agent_session: {value: $session_id}
  }'
}

case "$1 $2" in
"pane current")
  if [[ $FAKE_SCENARIO == stale-current ]]; then
    echo '{"error":{"code":"pane_not_found","message":"pane not found"}}' >&2
    exit 1
  fi
  jq -cn '{result: {pane: {
    pane_id: "current-pane",
    tab_id: "tab-1",
    workspace_id: "workspace-1",
    agent: "claude"
  }}}'
  ;;
"agent list")
  if [[ $FAKE_SCENARIO == replaced ]]; then
    listed_id='"old-session"'
  elif [[ $FAKE_SCENARIO == concurrent ]]; then
    listed_id=null
  else
    listed_id=$(session_id)
  fi
  jq -cn --argjson session_id "$listed_id" --arg status "$(agent_status_value)" --argjson cwd "${FAKE_CWD_JSON:-\"/repo\"}" '{result: {agents: [{
    pane_id: "peer-pane",
    tab_id: "tab-1",
    workspace_id: "workspace-1",
    agent: "codex",
    agent_status: $status,
    cwd: $cwd,
    agent_session: {value: $session_id}
  }]}}'
  ;;
"agent get")
  jq -cn --argjson agent "$(agent_json)" '{result: {agent: $agent}}'
  ;;
"agent prompt")
  bump prompt-count >/dev/null
  printf '%s' "$4" >"$FAKE_STATE/prompt-text"
  printf '%s\n' "$@" >"$FAKE_STATE/prompt-argv"
  sed -nE 's/^Finish your reply.*concatenation of HERDRPEEREND and ([0-9a-f]+),.*/HERDRPEEREND\1/p' <<<"$4" >"$FAKE_STATE/marker"
  if [[ $FAKE_SCENARIO == bootstrap || $FAKE_SCENARIO == delayed-bootstrap ]]; then
    touch "$FAKE_STATE/session-created"
  fi
  # Real herdr writes server errors as JSON on stderr and exits 1.
  case $FAKE_SCENARIO in
  prompt-stalled | prompt-timeout | prompt-error-other)
    code=${FAKE_SCENARIO#prompt-}
    [[ $code != stalled ]] || code=agent_prompt_stalled
    [[ $code != error-other ]] || code=internal_error
    jq -cn --arg code "$code" '{error: {code: $code, message: "fake"}, id: "cli:agent:prompt"}' >&2
    exit 1
    ;;
  prompt-error-garbage)
    printf 'not json\n' >&2
    exit 1
    ;;
  esac
  jq -cn '{result: {status: "done"}}'
  ;;
"agent read")
  printf '%s\n' "$@" >"$FAKE_STATE/read-argv"
  if [[ -f $FAKE_STATE/prompt-count ]] && [[ " $* " != *' --source visible '* ]]; then
    echo 'completion polling must not scroll the peer' >&2
    exit 3
  fi
  marker=''
  [[ ! -s $FAKE_STATE/marker ]] || read -r marker <"$FAKE_STATE/marker"
  # Counted for every scenario, including the failing one: the release clock keys off
  # attempts, and an attempt that dies is still an attempt.
  read_count=$(bump read-count)
  case $FAKE_SCENARIO in
  marker-sidebar)
    printf '  %s                  tests/test-herdr-peer.sh +11\n' "$marker"
    ;;
  marker-suffix)
    printf '%s is not a completion line\n' "$marker"
    printf '%sx\n' "$marker"
    printf 'Finish with %s and nothing else.\n' "$marker"
    # Every possible character wrap of the actual request must remain harmless.
    for width in 16 20 24 32 40; do fold -w "$width" "$FAKE_STATE/prompt-text"; done
    ;;
  read-fail)
    printf 'fake read failure\n' >&2
    exit 3
    ;;
  marker-ok | marker-busy | marker-then-blocked | settle-reset | budget-spent | prompt-stalled | prompt-timeout | \
    replaced-after-send | cleared-after-send | kind-changed-after-send | no-session)
    printf '%s\n' "$marker"
    ;;
  marker-second)
    ((read_count < 2)) || printf '%s\n' "$marker"
    ;;
  marker-late)
    count=$read_count
    # The request is echoed into the pane with the marker mid-sentence; an anchored
    # search must not treat that as the reply.
    printf 'Finish your reply with a final line that contains only %s and nothing else.\n' "$marker"
    printf '001\n002\n003\n'
    if ((count >= 3)); then
      printf '%s\n' "$marker"
      # Output after the marker: `grep -q` would stop reading here and, under
      # pipefail, a SIGPIPE producer would look like an absent marker.
      seq 1 200000
    fi
    ;;
  *)
    jq -cn '{result: {text: "peer output"}}'
    ;;
  esac
  ;;
*)
  printf 'unexpected fake herdr command: %q %q\n' "${1:-}" "${2:-}" >&2
  exit 64
  ;;
esac
EOF
chmod +x "$test_dir/bin/herdr"

cat >"$test_dir/bin/sleep" <<'EOF'
#!/usr/bin/env bash
count=0
[[ ! -f $FAKE_STATE/sleep-count ]] || read -r count <"$FAKE_STATE/sleep-count"
printf '%s\n' "$((count + 1))" >"$FAKE_STATE/sleep-count"
EOF
chmod +x "$test_dir/bin/sleep"

# A controllable clock, kept out of "$test_dir/bin" so only the cases that ask for it
# are affected. It freezes time until released, then jumps far past any deadline.
#
# FAKE_CLOCK_RELEASE names a counter the fake herdr keeps, as COUNTER:THRESHOLD, so a
# case says "once the prompt is out" or "after three reads" and stays out of the
# wrapper's own `date` call order. FAKE_CLOCK_JUMP_AFTER counts those calls instead,
# for the two cases whose subject is that order rather than an observable event.
mkdir -p "$test_dir/clockbin"
cat >"$test_dir/clockbin/date" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

now=1700000000
released=false

if [[ -n ${FAKE_CLOCK_RELEASE:-} ]]; then
  counter=${FAKE_CLOCK_RELEASE%%:*}
  threshold=${FAKE_CLOCK_RELEASE##*:}
  reached=0
  [[ ! -f $FAKE_STATE/$counter ]] || read -r reached <"$FAKE_STATE/$counter"
  ((reached < threshold)) || released=true
else
  count=0
  [[ ! -f $FAKE_STATE/clock-count ]] || read -r count <"$FAKE_STATE/clock-count"
  count=$((count + 1))
  printf '%s\n' "$count" >"$FAKE_STATE/clock-count"
  ((count <= ${FAKE_CLOCK_JUMP_AFTER:-1})) || released=true
fi

[[ $released == false ]] || now=$((now + 100000))
printf '%s\n' "$now"
EOF
chmod +x "$test_dir/clockbin/date"

reset_state() {
  rm -f \
    "$test_dir/prompt-called" \
    "$test_dir/prompt-count" \
    "$test_dir/prompt-text" \
    "$test_dir/prompt-argv" \
    "$test_dir/read-argv" \
    "$test_dir/marker" \
    "$test_dir/screen" \
    "$test_dir/read-count" \
    "$test_dir/status-count" \
    "$test_dir/clock-count" \
    "$test_dir/sleep-count" \
    "$test_dir/session-created" \
    "$test_dir/get-count"
}

run_wrapper() {
  local scenario=$1
  shift
  FAKE_SCENARIO=$scenario \
    FAKE_STATE="$test_dir" \
    HERDR_ENV=1 \
    HERDR_PANE_ID=current-pane \
    PATH="$test_dir/bin:$PATH" \
    "$wrapper" "$@"
}

run_wrapper_clock() {
  local scenario=$1 jump=$2
  shift 2
  FAKE_SCENARIO=$scenario \
    FAKE_STATE="$test_dir" \
    FAKE_CLOCK_JUMP_AFTER=$jump \
    HERDR_ENV=1 \
    HERDR_PANE_ID=current-pane \
    PATH="$test_dir/clockbin:$test_dir/bin:$PATH" \
    "$wrapper" "$@"
}

# Time stands still until the fake herdr has reached COUNTER:THRESHOLD, so the budget
# expires at a point the case names rather than one the wall clock picks.
run_wrapper_release() {
  local scenario=$1 release=$2
  shift 2
  FAKE_SCENARIO=$scenario \
    FAKE_STATE="$test_dir" \
    FAKE_CLOCK_RELEASE=$release \
    HERDR_ENV=1 \
    HERDR_PANE_ID=current-pane \
    PATH="$test_dir/clockbin:$test_dir/bin:$PATH" \
    "$wrapper" "$@"
}

prompt_count() {
  local count=0
  [[ ! -f $test_dir/prompt-count ]] || read -r count <"$test_dir/prompt-count"
  printf '%s' "$count"
}

if CODEX_THREAD_ID=thread-fixture run_wrapper stale-current prompt test >"$test_dir/stale-output" 2>&1; then
  echo 'expected a stale current pane to block sending' >&2
  exit 1
fi
grep -qF 'codex --no-daemon resume thread-fixture' "$test_dir/stale-output"
[[ $(prompt_count) == 0 ]]

resolve_output=$(run_wrapper uninitialized resolve)
jq -e '
  .agent == "codex" and
  .pane_id == "peer-pane" and
  .agent_session_id == null and
  .session_state == "uninitialized"
' <<<"$resolve_output" >/dev/null

read_output=$(run_wrapper uninitialized read)
jq -e '.result.text == "peer output"' <<<"$read_output" >/dev/null
grep -qxF -- 'visible' "$test_dir/read-argv"
grep -qxF -- '120' "$test_dir/read-argv"

# herdr's agent_not_idle error points at --source visible, so read passes a source
# through in either option order.
run_wrapper stable read --source visible --lines 40 >/dev/null
grep -qxF -- 'visible' "$test_dir/read-argv"
grep -qxF -- '40' "$test_dir/read-argv"

for args in '--source bogus' '--source' '--lines 0' '--lines 10 extra'; do
  # shellcheck disable=SC2086 # each case is a list of separate arguments
  if run_wrapper stable read $args >/dev/null 2>&1; then
    printf 'expected invalid read arguments to fail: %s\n' "$args" >&2
    exit 1
  fi
done

resolve_output=$(run_wrapper concurrent resolve)
jq -e '.agent_session_id == "concurrent-session" and .session_state == "initialized"' <<<"$resolve_output" >/dev/null
read_output=$(run_wrapper concurrent read)
jq -e '.result.text == "peer output"' <<<"$read_output" >/dev/null

# The session-bootstrap cases use --no-marker so they keep exercising session
# semantics alone; the marker path has its own cases below.
reset_state
run_wrapper bootstrap prompt --no-marker 'first prompt' >/dev/null
[[ -f $test_dir/session-created ]]
[[ $(prompt_count) == 1 ]]

reset_state
run_wrapper delayed-bootstrap prompt --no-marker 'delayed first prompt' >/dev/null
[[ -f $test_dir/session-created ]]
[[ $(prompt_count) == 1 ]]
[[ $(<"$test_dir/get-count") == 3 ]]

# A session id that never arrives is reported, not fatal: herdr has attributed Codex
# ids to the wrong pane, and the marker alone proves the reply.
reset_state
run_wrapper no-session prompt --no-marker 'delivered without session' >"$test_dir/no-session.out"
[[ $(prompt_count) == 1 ]]
tail -n 1 "$test_dir/no-session.out" | jq -e '.completion == "unconfirmed" and .session == "uninitialized"' >/dev/null

reset_state
run_wrapper no-session prompt --timeout 60000 'confirmed without session' >"$test_dir/no-session-marker.out"
[[ $(prompt_count) == 1 ]]
tail -n 1 "$test_dir/no-session-marker.out" | jq -e '.completion == "confirmed" and .session == "uninitialized"' >/dev/null

reset_state
run_wrapper stable prompt --no-marker 'existing session' >/dev/null
[[ $(prompt_count) == 1 ]]

reset_state
if run_wrapper concurrent prompt 'must retry' >"$test_dir/concurrent.out" 2>"$test_dir/concurrent.err"; then
  printf 'expected concurrent session initialization to fail\n' >&2
  exit 1
fi
grep -F 'peer agent session initialized during resolution; retry' "$test_dir/concurrent.err" >/dev/null
[[ $(prompt_count) == 0 ]]

reset_state
if run_wrapper replaced prompt 'must fail' >"$test_dir/replaced.out" 2>"$test_dir/replaced.err"; then
  printf 'expected session replacement to fail\n' >&2
  exit 1
fi
grep -F 'peer agent session changed during resolution' "$test_dir/replaced.err" >/dev/null
[[ $(prompt_count) == 0 ]]

for scenario in invalid-false invalid-empty invalid-number; do
  if run_wrapper "$scenario" resolve >"$test_dir/$scenario.out" 2>"$test_dir/$scenario.err"; then
    printf 'expected invalid session id to fail: %s\n' "$scenario" >&2
    exit 1
  fi
  grep -F 'failed to parse the peer agent session id' "$test_dir/$scenario.err" >/dev/null
done

# The wrapper appends the completion instruction and reports confirmed once the peer
# echoes the marker on a line of its own.
reset_state
run_wrapper marker-ok prompt --timeout 5000 'confirmed round' >"$test_dir/marker-ok.out"
if grep -qE 'HERDRPEEREND[0-9a-f]+' "$test_dir/prompt-text"; then
  echo 'request must not contain the complete completion marker' >&2
  exit 1
fi
grep -qE 'concatenation of HERDRPEEREND and [0-9a-f]+,' "$test_dir/prompt-text"
grep -qF 'Finish your reply with a final line' "$test_dir/prompt-text"
[[ $(prompt_count) == 1 ]]
tail -n 1 "$test_dir/marker-ok.out" | jq -e '
  .type == "herdr_peer_prompt" and
  .completion == "confirmed" and
  .readiness == "confirmed" and
  .full_answer_capture == "unverified" and
  .session == "initialized" and
  (.marker | startswith("HERDRPEEREND"))
' >/dev/null
grep -qxF -- 'visible' "$test_dir/read-argv"

reset_state
run_wrapper marker-sidebar prompt --timeout 5000 'sidebar round' >"$test_dir/sidebar.out"
tail -n 1 "$test_dir/sidebar.out" | jq -e '.completion == "confirmed" and .readiness == "confirmed"' >/dev/null

reset_state
if run_wrapper_release marker-suffix read-count:2 prompt --timeout 1000 'invalid marker rows' >"$test_dir/suffix.out" 2>"$test_dir/suffix.err"; then
  echo 'expected inline and suffixed markers to remain unconfirmed' >&2
  exit 1
fi
tail -n 1 "$test_dir/suffix.out" | jq -e '.completion == "unconfirmed"' >/dev/null

# The case the marker exists for: the send returns while the reply is still partial,
# the echoed request must not be mistaken for it, output continues past the marker,
# and the peer stays working through its post-answer hook.
reset_state
run_wrapper marker-late prompt --timeout 60000 'late marker round' >"$test_dir/marker-late.out"
[[ $(prompt_count) == 1 ]]
[[ $(<"$test_dir/read-count") -ge 3 ]]
tail -n 1 "$test_dir/marker-late.out" | jq -e '.completion == "confirmed" and .readiness == "confirmed"' >/dev/null

# A marker that never lands means delivered but unconfirmed, and must not be resent.
# The budget has to run out after two fruitless reads, so the clock is held until the
# marker search has actually run and come up empty.
reset_state
if run_wrapper_release marker-missing read-count:2 prompt --timeout 1000 'never finishes' >"$test_dir/missing.out" 2>"$test_dir/missing.err"; then
  printf 'expected a missing completion marker to fail\n' >&2
  exit 1
fi
grep -F 'completion marker never appeared' "$test_dir/missing.err" >/dev/null
grep -F 'do not retry automatically' "$test_dir/missing.err" >/dev/null
[[ $(prompt_count) == 1 ]]
[[ $(<"$test_dir/read-count") -ge 2 ]]
tail -n 1 "$test_dir/missing.out" | jq -e '.completion == "unconfirmed"' >/dev/null

# A pane that cannot be read is transient, not an absent marker, so it keeps polling
# and still ends as delivered-but-unconfirmed. Three failed reads have to fit inside
# the budget for that to mean anything, so the clock waits for them.
reset_state
if run_wrapper_release read-fail read-count:3 prompt --timeout 1000 'unreadable pane' >"$test_dir/read-fail.out" 2>"$test_dir/read-fail.err"; then
  printf 'expected an unreadable pane to fail\n' >&2
  exit 1
fi
grep -F 'do not retry automatically' "$test_dir/read-fail.err" >/dev/null
[[ $(prompt_count) == 1 ]]
[[ $(<"$test_dir/read-count") -ge 3 ]]
tail -n 1 "$test_dir/read-fail.out" | jq -e '.completion == "unconfirmed"' >/dev/null

# A blocked peer is a dead end rather than something to wait out.
reset_state
if run_wrapper blocked-peer prompt --timeout 60000 'blocked peer' >"$test_dir/blocked.out" 2>"$test_dir/blocked.err"; then
  printf 'expected a blocked peer to fail\n' >&2
  exit 1
fi
grep -F 'peer is blocked' "$test_dir/blocked.err" >/dev/null
grep -F 'do not retry automatically' "$test_dir/blocked.err" >/dev/null
[[ $(prompt_count) == 1 ]]
tail -n 1 "$test_dir/blocked.out" | jq -e '.completion == "unconfirmed"' >/dev/null

# A session id that changes mid-poll is recorded; the marker still confirms the reply.
reset_state
run_wrapper replaced-after-send prompt --timeout 60000 'session changes mid-poll' >"$test_dir/replaced-after.out"
[[ $(prompt_count) == 1 ]]
tail -n 1 "$test_dir/replaced-after.out" | jq -e '.completion == "confirmed" and .session == "changed"' >/dev/null

# A known id that disappears is a change too.
reset_state
run_wrapper cleared-after-send prompt --timeout 60000 'session cleared mid-poll' >"$test_dir/cleared-after.out"
[[ $(prompt_count) == 1 ]]
tail -n 1 "$test_dir/cleared-after.out" | jq -e '.completion == "confirmed" and .session == "changed"' >/dev/null

# A different agent kind in the pane is still a replacement. It owes the caller a
# verdict and the reminder that the prompt is already out; the die is buried in the
# identity recheck.
reset_state
if run_wrapper kind-changed-after-send prompt --timeout 60000 'kind changes mid-poll' >"$test_dir/kind-changed.out" 2>"$test_dir/kind-changed.err"; then
  printf 'expected a peer of another kind after delivery to fail\n' >&2
  exit 1
fi
grep -F 'peer is no longer the expected codex agent' "$test_dir/kind-changed.err" >/dev/null
grep -F 'already delivered or its delivery is unknown' "$test_dir/kind-changed.err" >/dev/null
[[ $(prompt_count) == 1 ]]
tail -n 1 "$test_dir/kind-changed.out" | jq -e '.type == "herdr_peer_prompt" and .completion == "unconfirmed"' >/dev/null

# agent_prompt_stalled only means herdr saw no working state within five seconds, so
# the wrapper keeps looking for the marker.
reset_state
run_wrapper prompt-stalled prompt --timeout 60000 'stalled send' >"$test_dir/stalled.out" 2>"$test_dir/stalled.err"
[[ $(prompt_count) == 1 ]]
grep -F '"agent_prompt_stalled"' "$test_dir/stalled.err" >/dev/null
tail -n 1 "$test_dir/stalled.out" | jq -e '.completion == "confirmed"' >/dev/null

# herdr's own timeout spends the whole budget, so the marker search has to read the
# screen once past the deadline instead of giving up unread.
reset_state
run_wrapper_release prompt-timeout prompt-count:1 prompt --timeout 1000 'herdr timeout' >"$test_dir/herdr-timeout.out" 2>/dev/null
[[ $(prompt_count) == 1 ]]
[[ $(<"$test_dir/read-count") == 1 ]]
tail -n 1 "$test_dir/herdr-timeout.out" | jq -e '.completion == "confirmed" and .readiness == "unconfirmed"' >/dev/null

# Any other failure, or stderr that is not herdr's JSON, leaves delivery unknown and
# stops without polling.
for scenario in prompt-error-other prompt-error-garbage; do
  reset_state
  if run_wrapper "$scenario" prompt --timeout 60000 'failed send' >"$test_dir/$scenario.out" 2>"$test_dir/$scenario.err"; then
    printf 'expected a failed send to fail: %s\n' "$scenario" >&2
    exit 1
  fi
  grep -F 'whether the prompt reached the peer is unknown' "$test_dir/$scenario.err" >/dev/null
  grep -F 'already delivered or its delivery is unknown' "$test_dir/$scenario.err" >/dev/null
  [[ $(prompt_count) == 1 ]]
  [[ ! -f $test_dir/read-count ]]
  tail -n 1 "$test_dir/$scenario.out" | jq -e '.completion == "unconfirmed"' >/dev/null
done

# --no-marker has nothing to settle a stalled send with, so it stays a failure.
reset_state
if run_wrapper prompt-stalled prompt --no-marker 'stalled verbatim' >/dev/null 2>"$test_dir/stalled-no-marker.err"; then
  printf 'expected a stalled --no-marker send to fail\n' >&2
  exit 1
fi
grep -F 'whether the prompt reached the peer is unknown' "$test_dir/stalled-no-marker.err" >/dev/null

# Options placed before the subcommand get a hint, not just the usage text.
if run_wrapper stable --timeout 1000 prompt 'misplaced option' >/dev/null 2>"$test_dir/misplaced.err"; then
  printf 'expected an option before the subcommand to fail\n' >&2
  exit 1
fi
grep -F 'options go after the subcommand' "$test_dir/misplaced.err" >/dev/null

# The settle loop must survive a peer that goes back to working after it had already
# started counting, not merely one that is slow to become idle.
reset_state
run_wrapper settle-reset prompt --timeout 60000 'settle resets' >"$test_dir/settle.out"
[[ $(prompt_count) == 1 ]]
[[ $(<"$test_dir/status-count") -ge 5 ]]
tail -n 1 "$test_dir/settle.out" | jq -e '.completion == "confirmed" and .readiness == "confirmed"' >/dev/null

# The send is handed what is left of the shared budget, not the requested amount a
# second time. The clock is frozen throughout: on the real one a second boundary
# between the deadline and the send would legitimately abort the run.
reset_state
run_wrapper_clock marker-ok 50 prompt --timeout 1 'derived budget' >/dev/null
[[ $(prompt_count) == 1 ]]
grep -qxF -- '--timeout' "$test_dir/prompt-argv"
grep -qxF -- '1000' "$test_dir/prompt-argv"

# A budget already spent during resolution stops before a new send starts. Nothing
# was delivered, so this failure must not carry the delivered warning.
reset_state
if run_wrapper_clock budget-spent 1 prompt --timeout 1000 'too late to send' >"$test_dir/spent.out" 2>"$test_dir/spent.err"; then
  printf 'expected an exhausted budget to stop before sending\n' >&2
  exit 1
fi
grep -F 'budget was spent before the prompt could be sent' "$test_dir/spent.err" >/dev/null
if grep -qF 'already delivered' "$test_dir/spent.err"; then
  printf 'unexpected delivered warning for a prompt that was never sent\n' >&2
  exit 1
fi
[[ $(prompt_count) == 0 ]]
[[ ! -s $test_dir/spent.out ]]

# --no-marker sends the prompt verbatim and never claims completion.
reset_state
run_wrapper marker-missing prompt --no-marker 'verbatim prompt' >"$test_dir/no-marker.out"
[[ $(prompt_count) == 1 ]]
[[ $(<"$test_dir/prompt-text") == 'verbatim prompt' ]]
tail -n 1 "$test_dir/no-marker.out" | jq -e '.completion == "unconfirmed" and .marker == null' >/dev/null

# observe: the saved marker on the peer recorded in peer.json, never a new prompt.
repo="$test_dir/repo"
git init -q "$repo"
printf '.kokatsu/\n' >"$repo/.gitignore"
task="$repo/.kokatsu/herdr-peer/task-1"
mkdir -p "$task"
marker=HERDRPEEREND0123abcd
saved_verdict() {
  printf 'raw herdr output\n'
  jq -nc --arg session "${1:-initialized}" --arg marker "$marker" \
    '{type: "herdr_peer_prompt", completion: "unconfirmed", readiness: "unconfirmed", session: $session, marker: $marker, full_answer_capture: "unverified"}'
}
record_peer() {
  jq -nc --argjson session "${1:-\"stable-session\"}" --arg pane "${2:-peer-pane}" --arg kind "${3:-codex}" \
    '{agent: $kind, pane_id: $pane, tab_id: "tab-1", workspace_id: "workspace-1", cwd: "/repo", agent_session_id: $session}' >"$task/peer.json"
}
observe_case() {
  local scenario=$1
  shift
  reset_state
  printf '%s\n' "$marker" >"$test_dir/marker"
  (cd "$repo" && run_wrapper "$scenario" observe "$@" "$task")
}
expect_observe_stop() {
  local want=$1 scenario=$2
  shift 2
  if observe_case "$scenario" "$@" >"$test_dir/observe.out" 2>"$test_dir/observe.err"; then
    printf 'expected observe to stop: %s\n' "$want" >&2
    exit 1
  fi
  grep -qF -- "$want" "$test_dir/observe.err"
  [[ $(prompt_count) == 0 ]]
}

saved_verdict >"$task/transport.out"
record_peer
observe_case marker-ok --timeout 60000 >"$test_dir/observe.out"
[[ $(prompt_count) == 0 ]]
jq -e '.type == "herdr_peer_observe" and .completion == "confirmed" and .readiness == "confirmed" and .marker == "HERDRPEEREND0123abcd"' "$test_dir/observe.out" >/dev/null
grep -qxF -- 'visible' "$test_dir/read-argv"

# A peer recorded before its first prompt may have initialized since.
record_peer null
observe_case marker-ok --timeout 60000 | jq -e '.completion == "confirmed"' >/dev/null

record_peer '"other-session"'
expect_observe_stop 'peer session no longer matches peer.json' marker-ok
record_peer '"stable-session"' other-pane
expect_observe_stop 'peer no longer matches peer.json' marker-ok
record_peer '"stable-session"' peer-pane claude
expect_observe_stop 'peer no longer matches peer.json' marker-ok
record_peer

saved_verdict changed >"$task/transport.out"
expect_observe_stop 'session: changed' marker-ok
for broken in 'no verdict line' '{"type":"herdr_peer_prompt","marker":null}' '{"type":"other","marker":"HERDRPEEREND1"}'; do
  printf '%s\n' "$broken" >"$task/transport.out"
  expect_observe_stop 'does not end in a verdict with a marker' marker-ok
done
saved_verdict >"$task/transport.out"

# blocked-peer reports blocked once a prompt has gone out.
reset_state
printf '1\n' >"$test_dir/prompt-count"
printf '%s\n' "$marker" >"$test_dir/marker"
if (cd "$repo" && run_wrapper blocked-peer observe "$task") >/dev/null 2>"$test_dir/observe.err"; then
  echo 'expected observe to stop on a blocked peer' >&2
  exit 1
fi
grep -qF 'peer is blocked' "$test_dir/observe.err"
if grep -qF 'already delivered' "$test_dir/observe.err"; then
  echo 'observe sends nothing, so it must not warn about a delivered prompt' >&2
  exit 1
fi
[[ $(<"$test_dir/prompt-count") == 1 ]]

reset_state
if (cd "$repo" && run_wrapper_release marker-missing read-count:2 observe --timeout 1000 "$task") >"$test_dir/observe.out" 2>"$test_dir/observe.err"; then
  echo 'expected observe to fail when the marker never appears' >&2
  exit 1
fi
grep -qF 'did not appear within the observation budget' "$test_dir/observe.err"
jq -e '.completion == "unconfirmed" and .readiness == "unconfirmed"' "$test_dir/observe.out" >/dev/null
[[ $(<"$test_dir/read-count") -ge 2 ]]

# Marker found, but the peer keeps working past the budget.
reset_state
printf '1\n' >"$test_dir/prompt-count"
printf '%s\n' "$marker" >"$test_dir/marker"
(cd "$repo" && run_wrapper_release marker-busy status-count:3 observe --timeout 1000 "$task") >"$test_dir/observe.out"
jq -e '.completion == "confirmed" and .readiness == "unconfirmed"' "$test_dir/observe.out" >/dev/null

# A marker that first shows after the budget ran out during the wait is not taken.
reset_state
printf '%s\n' "$marker" >"$test_dir/marker"
if (cd "$repo" && run_wrapper_release marker-second sleep-count:1 observe --timeout 1000 "$task") >"$test_dir/observe.out" 2>/dev/null; then
  echo 'expected observe to ignore a marker read after the deadline' >&2
  exit 1
fi
jq -e '.completion == "unconfirmed"' "$test_dir/observe.out" >/dev/null
[[ $(<"$test_dir/read-count") == 1 ]]

# A peer that turns blocked after the marker ends the settle wait at once.
reset_state
printf '%s\n' "$marker" >"$test_dir/marker"
(cd "$repo" && run_wrapper marker-then-blocked observe --timeout 60000 "$task") >"$test_dir/observe.out"
jq -e '.completion == "confirmed" and .readiness == "unconfirmed" and .peer_status == "blocked"' "$test_dir/observe.out" >/dev/null
[[ $(<"$test_dir/sleep-count") == 1 ]]

mkdir -p "$repo/elsewhere"
cp "$task/transport.out" "$task/peer.json" "$repo/elsewhere/"
if (cd "$repo" && run_wrapper marker-ok observe "$repo/elsewhere") >/dev/null 2>"$test_dir/observe.err"; then
  echo 'expected observe to refuse a directory outside .kokatsu/herdr-peer' >&2
  exit 1
fi
grep -qF 'outside .kokatsu/herdr-peer' "$test_dir/observe.err"

# prepare: every refusal leaves nothing behind. The user's global excludes may
# already ignore .kokatsu, so only the repository's own rules count here.
export GIT_CONFIG_GLOBAL=/dev/null XDG_CONFIG_HOME="$test_dir/xdg"
prep="$test_dir/prep"
other="$test_dir/other"
outside="$test_dir/outside"
git init -q "$prep"
git init -q "$other"
mkdir -p "$prep/sub" "$outside"
prep_case() {
  local cwd=$1 dir=$2
  shift 2
  reset_state
  (cd "$dir" && FAKE_CWD_JSON=$cwd run_wrapper stable prepare "$@")
}
expect_prepare_stop() {
  local want=$1 cwd=$2
  if prep_case "$cwd" "$prep" >"$test_dir/prep.out" 2>"$test_dir/prep.err"; then
    printf 'expected prepare to stop: %s\n' "$want" >&2
    exit 1
  fi
  grep -qF -- "$want" "$test_dir/prep.err"
  [[ ! -s $test_dir/prep.out ]]
  [[ -z $(find "$outside" -mindepth 1) ]]
}
prep_json=$(jq -n --arg p "$prep" '$p')

expect_prepare_stop 'is not ignored' "$prep_json"
# Ignoring the result alone would leave peer.json and request.md untracked.
printf 'result.md\n' >"$prep/.gitignore"
expect_prepare_stop 'request.md is not ignored' "$prep_json"
# A rule for a fixed directory name says nothing about the generated one.
printf '/.kokatsu/herdr-peer/task/\n' >"$prep/.gitignore"
expect_prepare_stop 'is not ignored' "$prep_json"
[[ ! -e $prep/.kokatsu ]]
printf '.kokatsu/\n' >"$prep/.gitignore"

ln -s "$outside" "$prep/.kokatsu"
expect_prepare_stop 'is a symlink' "$prep_json"
unlink "$prep/.kokatsu"
mkdir "$prep/.kokatsu"
ln -s "$outside" "$prep/.kokatsu/herdr-peer"
expect_prepare_stop 'is a symlink' "$prep_json"
unlink "$prep/.kokatsu/herdr-peer"
rmdir "$prep/.kokatsu"

expect_prepare_stop 'must be this Git root' "$(jq -n --arg p "$prep/sub" '$p')"
expect_prepare_stop 'must be this Git root' "$(jq -n --arg p "$other" '$p')"
expect_prepare_stop 'does not exist here' "$(jq -n --arg p "$test_dir/missing" '$p')"
expect_prepare_stop 'reports no cwd' null
[[ ! -e $prep/.kokatsu ]]

# The caller may sit in a subdirectory; the peer may not.
prep_case "$prep_json" "$prep/sub" >"$test_dir/prep1.out"
prep_case "$prep_json" "$prep" >"$test_dir/prep2.out"
task_a=$(jq -er '.task_dir' "$test_dir/prep1.out")
task_b=$(jq -er '.task_dir' "$test_dir/prep2.out")
[[ $task_a != "$task_b" && $task_a == "$prep/.kokatsu/herdr-peer/"* ]]
[[ $(jq -er '.task_id' "$test_dir/prep1.out") == "${task_a##*/}" ]]
[[ $(ls -ld "$task_a") == drwx------* ]]
jq -e '.pane_id == "peer-pane" and .agent == "codex" and .agent_session_id == "stable-session"' "$task_a/peer.json" >/dev/null
[[ $(git -C "$prep" ls-files --others --exclude-standard) == .gitignore ]]
[[ $(prompt_count) == 0 ]]

# Round trip: prepare, prompt --expect on its file, observe on its directory.
reset_state
(cd "$prep" && run_wrapper marker-ok prompt --expect "$task_a/peer.json" --timeout 60000 'expected peer') >"$task_a/transport.out"
[[ $(prompt_count) == 1 ]]
tail -n 1 "$task_a/transport.out" | jq -e '.completion == "confirmed"' >/dev/null
(cd "$prep" && FAKE_STATE="$test_dir" FAKE_SCENARIO=marker-ok HERDR_ENV=1 PATH="$test_dir/bin:$PATH" "$wrapper" observe "$task_a") |
  jq -e '.completion == "confirmed"' >/dev/null
[[ $(prompt_count) == 1 ]]

expect_send() {
  local file=$1
  reset_state
  run_wrapper stable prompt --timeout 60000 --expect "$file" --no-marker 'expect accepted' >/dev/null
  [[ $(prompt_count) == 1 ]]
}
expect_refused() {
  local want=$1 file=$2
  reset_state
  if run_wrapper stable prompt --expect "$file" 'must not send' >"$test_dir/expect.out" 2>"$test_dir/expect.err"; then
    printf 'expected --expect to refuse: %s\n' "$want" >&2
    exit 1
  fi
  grep -qF -- "$want" "$test_dir/expect.err"
  if grep -qF 'already delivered' "$test_dir/expect.err"; then
    echo 'a refused --expect sent nothing, so it must not warn about delivery' >&2
    exit 1
  fi
  [[ $(prompt_count) == 0 ]]
  [[ ! -s $test_dir/expect.out ]]
}
recorded="$test_dir/recorded.json"
record() {
  jq -c "$1" "$task_a/peer.json" >"$recorded"
}
record '.agent_session_id = null'
expect_send "$recorded"
record '.'
expect_send "$recorded"
expect_refused 'lacks the peer identity' "$test_dir/no-such.json"
printf 'not json\n' >"$recorded"
expect_refused 'lacks the peer identity' "$recorded"
for filter in 'del(.tab_id)' '.tab_id = ""' '.agent_session_id = ""'; do
  record "$filter"
  expect_refused 'lacks the peer identity' "$recorded"
done
for filter in '.pane_id = "other-pane"' '.tab_id = "tab-2"' '.workspace_id = "workspace-2"' '.agent = "claude"'; do
  record "$filter"
  expect_refused 'peer no longer matches peer.json' "$recorded"
done
record '.agent_session_id = "other-session"'
expect_refused 'peer session no longer matches peer.json' "$recorded"
reset_state
record '.'
if run_wrapper uninitialized prompt --expect "$recorded" 'session cleared' >/dev/null 2>"$test_dir/expect.err"; then
  echo 'expected --expect to refuse a recorded session that is now null' >&2
  exit 1
fi
grep -qF 'peer session no longer matches peer.json' "$test_dir/expect.err"
[[ $(prompt_count) == 0 ]]

printf 'herdr-peer session tests passed\n'

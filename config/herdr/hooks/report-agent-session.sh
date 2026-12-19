#!/usr/bin/env bash
# Entry point for Herdr's own hooks, shared by the Claude Code and Codex
# SessionStart hooks. Nothing here may stop the session from starting.
#
# Usage: report-agent-session.sh session <claude|codex>

[[ ${HERDR_ENV:-} == 1 ]] || exit 0
agent=${2:-}

# The shared Codex daemon keeps the HERDR_PANE_ID of the pane that started it,
# so a session reported from under it would replace that pane's session.
if [[ $agent == codex ]]; then
  pid=$$
  while ((pid > 1)); do
    read -r pid args < <(ps -o ppid= -o args= -p "$pid" 2>/dev/null) || exit 0
    [[ $args =~ ^([^\ ]*/)?codex(\ -[^\ ]*(\ [^\ -][^\ ]*)?)*\ app-server(\ |$) ]] && exit 0
  done
fi

# The hook runs `python3 -`, which would import modules from the project.
PYTHONSAFEPATH=1 sh "$(dirname "$0")/herdr-agent-state-$agent.sh" "${1:-}" >/dev/null 2>&1
exit 0

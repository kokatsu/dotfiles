#!/usr/bin/env bash
set -euo pipefail

token=$1 agent=$2
shift 2
[[ $token =~ ^[0-9a-f]{32}$ ]]
export DOTFILES_HERDR_SESSION_DIR="/tmp/herdr-path-picker-$token"
mkdir -m 700 -- "$DOTFILES_HERDR_SESSION_DIR"
trap 'rm -rf -- "$DOTFILES_HERDR_SESSION_DIR"' EXIT

case "$agent" in
claude)
  plugin="$DOTFILES_HERDR_SESSION_DIR/claude"
  mkdir -p -- "$plugin/.claude-plugin" "$plugin/hooks"
  printf '%s\n' '{"name":"herdr-path-picker"}' >"$plugin/.claude-plugin/plugin.json"
  cat >"$plugin/hooks/hooks.json" <<'JSON'
{
  "hooks": {
    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "bash \"${CLAUDE_PLUGIN_ROOT}/record-session.sh\""
          }
        ]
      }
    ]
  }
}
JSON
  cat >"$plugin/record-session.sh" <<'BASH'
set -euo pipefail
ref=$(mktemp "$DOTFILES_HERDR_SESSION_DIR/ref.XXXXXX")
trap 'rm -f -- "$ref"' EXIT
if jq -er '.transcript_path | strings | select(startswith("/"))' >"$ref"; then
  mv -f -- "$ref" "$DOTFILES_HERDR_SESSION_DIR/session"
else
  rm -f -- "$DOTFILES_HERDR_SESSION_DIR/session"
fi
BASH
  claude --plugin-dir "$plugin" "$@"
  ;;
pi)
  extension="$DOTFILES_HERDR_SESSION_DIR/record-session.js"
  cat >"$extension" <<'JS'
import { renameSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";

export default function (pi) {
  const ref = join(process.env.DOTFILES_HERDR_SESSION_DIR, "session");
  pi.on("session_start", (_event, ctx) => {
    const file = ctx.sessionManager.getSessionFile();
    if (file) {
      writeFileSync(ref + ".tmp", file + "\n", { mode: 0o600 });
      renameSync(ref + ".tmp", ref);
    } else {
      rmSync(ref, { force: true });
    }
  });
}
JS
  pi --extension "$extension" "$@"
  ;;
esac

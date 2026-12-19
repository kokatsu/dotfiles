#!/usr/bin/env bash
# dc-agent が agent-resume.sh を前に連結し、コンテナの中で実行する。
# token は Herdr のペインで起動したときだけ渡され、パスピッカーがセッションを探す場所になる
set -euo pipefail

token=$1 terminal=$2 agent=$3
shift 3
if [[ -n $token ]]; then
  [[ $token =~ ^[0-9a-f]{32}$ ]]
  export DOTFILES_HERDR_SESSION_DIR="/tmp/herdr-path-picker-$token"
  mkdir -m 700 -- "$DOTFILES_HERDR_SESSION_DIR"
else
  DOTFILES_HERDR_SESSION_DIR=$(mktemp -d)
  export DOTFILES_HERDR_SESSION_DIR
fi
trap 'rm -rf -- "$DOTFILES_HERDR_SESSION_DIR"' EXIT

fill_resume_args "$agent" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" "$@"
# shellcheck disable=SC2154 # agent-resume.sh が設定する
set -- "${resume_args[@]}"
status=0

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
payload=$(cat)
# サブエージェントは自分の ID で動くので、メインのセッションを置き換えさせない
jq -e '.agent_id == null' <<<"$payload" >/dev/null || exit 0
ref=$(mktemp "$DOTFILES_HERDR_SESSION_DIR/ref.XXXXXX")
trap 'rm -f -- "$ref"' EXIT
if jq -er '.transcript_path | strings | select(startswith("/"))' <<<"$payload" >"$ref"; then
  mv -f -- "$ref" "$DOTFILES_HERDR_SESSION_DIR/session"
else
  rm -f -- "$DOTFILES_HERDR_SESSION_DIR/session"
fi
BASH
  claude --plugin-dir "$plugin" "$@" || status=$?
  print_resume "$DOTFILES_HERDR_SESSION_DIR/session" dc-agent claude || true
  ;;
codex)
  # hooks.json の SessionStart のフックが記録する。このリポジトリが管理していないコンテナで
  # フックが無ければ、何も出さない
  export DOTFILES_CODEX_SESSION_REF="$DOTFILES_HERDR_SESSION_DIR/codex"
  ! needs_no_daemon "$@" || set -- --no-daemon "$@"
  if [[ $terminal == herdr && -n $interactive ]]; then
    # Codex 0.179.0 は herdr で画像プレビューを検出するが、ペットの描画には別の端末判定を使う。
    export TERM_PROGRAM=WezTerm
  fi
  codex "$@" || status=$?
  print_resume "$DOTFILES_CODEX_SESSION_REF" dc-agent codex || true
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
  pi --extension "$extension" "$@" || status=$?
  ;;
esac
exit "$status"

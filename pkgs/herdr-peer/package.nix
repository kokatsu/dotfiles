# 本体は Claude Code と Codex の skill が同梱するスクリプト
{writeShellApplication}:
writeShellApplication {
  name = "herdr-peer";
  text = builtins.readFile ../../config/claude/skills/herdr-peer/scripts/herdr-peer;
}

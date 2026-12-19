{
  config,
  pkgs,
  lib,
  ...
}: {
  # .devcontainer のエージェントにホストと同じ設定とフックを渡す最小構成。
  # 設定を生成する module はホストと共有し、ホストの他の module は読まない
  imports = [
    ../home/catppuccin-palette.nix
    ../home/programs/claude-code.nix
    ../home/programs/codex
    ../home/programs/pi.nix
    ../home/themes/claude-code.nix
  ];

  catppuccin = {
    autoEnable = false;
    flavor = "macchiato";
    accent = "blue";
  };

  manual.manpages.enable = false;

  home = {
    username = "vscode";
    homeDirectory = "/home/vscode";
    stateVersion = "24.11";

    # settings.json と hooks.json が呼ぶコマンド、agent-guard が代わりに使うよう案内する
    # gomi と rg、エージェント本体
    packages = with pkgs; [
      agent-hooks
      cc-statusline
      claude-code
      codex
      fd
      gomi
      jq
      pi-coding-agent
      ripgrep
    ];

    file = {
      # ホストは herdr.nix が配置する
      ".config/herdr/hooks/report-agent-session.sh" = {
        source = ../../config/herdr/hooks/report-agent-session.sh;
        executable = true;
      };
    };

    activation.copyClaudeSettings =
      lib.hm.dag.entryAfter ["linkGeneration"]
      # bash
      ''
        TARGET="${config.xdg.configHome}/claude/settings.json"
        if [ -z "$DRY_RUN_CMD" ]; then
          (
            set -e
            tmp=$(mktemp "$TARGET.XXXXXX")
            trap 'rm -f "$tmp"' EXIT
            # devcontainer.json がホストで選択した /theme の slug を渡す。テーマを
            # 切り替える前から開いているホストのシェルは、もう入っていないテーマの slug を渡しうる
            theme=''${CC_STATUSLINE_THEME:-}
            [ -n "$theme" ] && [ -f "${config.xdg.configHome}/claude/themes/$theme.json" ] || theme=
            ${pkgs.jq}/bin/jq -se --arg theme "$theme" '
              if length == 1 and (.[0] | type) == "object" then .[0]
              else error("expected one settings object") end
              | . + {skipDangerousModePermissionPrompt: true}
              | if $theme != "" then .theme = "custom:\($theme)" else . end' \
              "${config.xdg.dataFile."claude-settings/settings.json".source}" > "$tmp"
            mv -fT -- "$tmp" "$TARGET"
          )
        fi
      '';
  };

  xdg.enable = true;
}

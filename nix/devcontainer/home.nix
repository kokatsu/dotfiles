{
  config,
  pkgs,
  lib,
  dotfilesDir,
  ...
}: {
  # .devcontainer のエージェントにホストと同じ設定とフックを渡す最小構成。
  # 設定を生成する module はホストと共有し、ホストの他の module は読まない
  imports = [
    ../home/ai-writing.nix
    ../home/catppuccin-palette.nix
    ../home/programs/claude-code.nix
    ../home/programs/codex.nix
    ../home/programs/pi.nix
    ../home/themes/claude-code.nix
  ];

  _module.args.validDotfilesDir = dotfilesDir;

  catppuccin = {
    autoEnable = false;
    flavor = "mocha";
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
      textlint-with-rules
    ];

    file = {
      # ホストは herdr.nix が配置する
      ".config/herdr/hooks/report-agent-session.sh" = {
        source = ../../.config/herdr/hooks/report-agent-session.sh;
        executable = true;
      };
      # ホストと同じく作業ツリーへリンクすると、Claude Code が
      # --dangerously-skip-permissions の確認を省く設定をリポジトリへ書き戻すため、下でコピーする
      ".config/claude/settings.json".enable = lib.mkForce false;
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
            # devcontainer.json がホストで選択した /theme の slug を渡す
            ${pkgs.jq}/bin/jq -se '
              if length == 1 and (.[0] | type) == "object" then .[0]
              else error("expected one settings object") end
              | . + {skipDangerousModePermissionPrompt: true}
              | if (env.CC_STATUSLINE_THEME // "") != ""
                then .theme = "custom:\(env.CC_STATUSLINE_THEME)" else . end' \
              "${dotfilesDir}/.config/claude/settings.json" > "$tmp"
            mv -fT -- "$tmp" "$TARGET"
          )
        fi
      '';
  };

  xdg.enable = true;
}

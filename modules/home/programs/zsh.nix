{
  config,
  lib,
  pkgs,
  inputs,
  dotfilesDir,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
  pluginDir = "${config.xdg.configHome}/zsh/plugins";
  # zeno のサーバは設定を一度だけ import してキャッシュし、Nix store のファイルは
  # mtime が固定なので変更を検出できない。止めておけば、クライアントが次の利用時に
  # ZENO_ROOT (この symlink 経由で新しい store を指す) から起動し直す。
  pkill =
    if isDarwin
    then "/usr/bin/pkill"
    else "${pkgs.procps}/bin/pkill";
  stopZenoServers = "${pkill} -f 'zeno\\.zsh-[^ ]*/src/server\\.ts' || true";
  plugins = {
    completion = inputs.zim-completion;
    environment = inputs.zim-environment;
    evalcache = inputs.zsh-evalcache;
    git = inputs.zim-git;
    input = inputs.zim-input;
    termtitle = inputs.zim-termtitle;
    utility = inputs.zim-utility;
    zsh-autosuggestions = "${pkgs.zsh-autosuggestions}/share/zsh-autosuggestions";
    zsh-completions = "${pkgs.zsh-completions}/share/zsh/site-functions";
    # -w がないと _zsh-defer-resume が widget として呼ばれず、PENDING と
    # KEYS_QUEUED_COUNT が未定義になるため、キー入力があっても遅延タスクが止まらない
    zsh-defer = "${pkgs.zsh-defer.overrideAttrs {
      postPatch = ''
        substituteInPlace zsh-defer.plugin.zsh \
          --replace-fail 'zle -F $fd _zsh-defer-resume' 'zle -F -w $fd _zsh-defer-resume'
      '';
    }}/share/zsh-defer";
    zsh-history-substring-search = "${pkgs.zsh-history-substring-search}/share/zsh-history-substring-search";
    zsh-syntax-highlighting = "${pkgs.zsh-syntax-highlighting}/share/zsh-syntax-highlighting";
  };
in {
  home = {
    activation = {
      # evalcache は初期化コマンドの文字列だけをキーにするため、mise activate 等が
      # 出力に焼き込む store パス入りの PATH は世代が変わっても更新されない。
      # 世代切り替え時に消して次のシェルで再生成させる。
      # brew shellenv は store パスを含まず、同期実行のため再生成メッセージが
      # 毎回見えるので対象から外す。
      clearZshEvalcache =
        lib.hm.dag.entryAfter ["linkGeneration"]
        # bash
        ''
          if [ -d "${config.xdg.cacheHome}/zsh-evalcache" ]; then
            $DRY_RUN_CMD find "${config.xdg.cacheHome}/zsh-evalcache" -maxdepth 1 \
              \( -name 'init-*.sh' -o -name 'init-*.sh.zwc' \) \
              ! -name 'init-brew-*' -delete
          fi
        '';
    };

    file =
      lib.mapAttrs' (name: source: lib.nameValuePair "${pluginDir}/${name}" {inherit source;}) plugins
      // {
        "${config.xdg.configHome}/zsh/.zshrc".source = ../../../config/zsh/.zshrc;
        "${config.xdg.configHome}/zsh/ls-colors".source = pkgs.runCommand "ls-colors" {} ''
          ${lib.getExe pkgs.vivid} generate catppuccin-${config.catppuccin.flavor} > "$out"
        '';
        "${config.xdg.configHome}/zsh/config.d".source = config.lib.file.mkOutOfStoreSymlink "${dotfilesDir}/config/zsh/config.d";
        "${config.xdg.configHome}/zsh/functions.d".source = config.lib.file.mkOutOfStoreSymlink "${dotfilesDir}/config/zsh/functions.d";
        "${pluginDir}/zeno.zsh" = {
          source = pkgs.zeno-zsh;
          force = true;
          onChange = stopZenoServers;
        };

        "${config.xdg.configHome}/zsh/functions.zsh".source = ../../../config/zsh/functions.zsh;
        "${config.xdg.configHome}/zeno/config.ts" = {
          source = ../../../config/zeno/config.ts;
          onChange = stopZenoServers;
        };
        "${config.xdg.configHome}/zsh/darwin.zsh".source = ../../../config/zsh/darwin.zsh;
        "${config.xdg.configHome}/zsh/linux.zsh".source = ../../../config/zsh/linux.zsh;
        "${config.xdg.configHome}/zsh/wezterm-integration.sh".source = pkgs.fetchurl {
          url = "https://raw.githubusercontent.com/wezterm/wezterm/50056b5fbe20d95b72a54a808ef8ab6b31504134/assets/shell-integration/wezterm.sh";
          hash = "sha256-GQGDcxMHv04TEaFguHXi0dOoOX5VUR2He4XjTxPuuaw=";
        };

        # $ZDOTDIR/.zshenv - Nix環境とZDOTDIR設定
        # ~/.zshenv は使用せず、$ZDOTDIR/.zshenv に全ての設定を集約
        "${config.xdg.configHome}/zsh/.zshenv".text =
          # bash
          ''
            # PATH/fpath の重複を排除 (先勝ち = 優先度の高い方を残す)
            # 下の hm-session-vars 再 source と nix-profile prepend、config.d/*.zsh の
            # 無条件 PATH 追加により、シェルをネストするたび PATH が 1 階層 +16 で
            # 増殖する (herdr → tmux → Claude Code → シェル で顕著)。
            # 非対話シェルでも効かせたいので .zshrc ではなく .zshenv の先頭に置く。
            typeset -gU path fpath PATH

            # /etc/zshrcをスキップ (nix-darwinが生成するcompinit呼び出しを回避)
            # Zimfwのcompletionモジュールが補完を管理する
            export NOSYSZSHRC=1
            skip_global_compinit=1

            if [ -e '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh' ]; then
              . '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh'
            fi

            # Nix profile PATH (シングルユーザーインストール用)
            if [ -e "${config.home.profileDirectory}/bin" ]; then
              export PATH="${config.home.profileDirectory}/bin:$PATH"
            fi

            # 親シェルから継承された場合にスキップされるのを防ぐため、ガード変数をリセット
            # (standalone Home Manager のみ使うため /etc/profiles/per-user は見ない)
            unset __HM_SESS_VARS_SOURCED
            if [ -e "${config.home.profileDirectory}/etc/profile.d/hm-session-vars.sh" ]; then
              . "${config.home.profileDirectory}/etc/profile.d/hm-session-vars.sh"
            fi
            # nono-agent の中では専用の設定ディレクトリを保つ
            if [ -n "''${NONO_AGENT_DATA:-}" ]; then
              export CLAUDE_CONFIG_DIR="$NONO_AGENT_DATA/claude" CODEX_HOME="$NONO_AGENT_DATA/codex" PI_CODING_AGENT_DIR="$NONO_AGENT_DATA/pi"
            fi
            # XDG_CONFIG_HOME / ZDOTDIR は hm-session-vars.sh と ~/.zshenv が設定する
          '';

        # 新しいターミナルでは ZDOTDIR が未設定のため ~/.zshenv が読み込まれる
        # zsh は zshenv を一度しか読み込まないため、ここで $ZDOTDIR/.zshenv を source する
        ".zshenv".text =
          # bash
          ''
            export ZDOTDIR="$HOME/.config/zsh"
            [ -f "$ZDOTDIR/.zshenv" ] && . "$ZDOTDIR/.zshenv"
          '';
      };
  };
}

{
  config,
  lib,
  pkgs,
  dotfilesDir,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isLinux isDarwin;
  inherit (config.lib.file) mkOutOfStoreSymlink;

  openaiDomains = [
    "api.openai.com"
    "auth.openai.com"
    "chatgpt.com"
    "developers.openai.com"
  ];

  # リポジトリを直接参照していて、switch を挟まず隔離の外で実行されるもの
  livePaths = [
    "config/claude"
    "config/herdr/plugins"
    "config/nvim"
    "config/wezterm"
    "config/zsh/config.d"
    "config/zsh/functions.d"
  ];
  # 親ディレクトリの rename による差し替えも防ぐ
  liveParents = lib.unique (lib.concatMap (path: let
      parts = lib.init (lib.splitString "/" path);
    in
      lib.genList (n: lib.concatStringsSep "/" (lib.take (n + 1) parts)) (lib.length parts))
    livePaths);

  mkProfile = {
    name,
    allow,
    read ? [],
    allowDomain,
  }:
    builtins.toJSON {
      extends = "default";
      meta = {
        inherit name;
        version = "1.0.0";
      };
      groups.include = [
        "node_runtime"
        "rust_runtime"
        "python_runtime"
        "nix_runtime"
        "git_config"
        {
          name = "linux_sysfs_read";
          when = "linux";
        }
        "unlink_protection"
      ];
      security = {
        signal_mode = "isolated";
        ipc_mode = "shared_memory_only";
      };
      filesystem = {
        inherit allow read;
      };
      network.allow_domain = allowDomain;
      workdir.access = "readwrite";
      # Linux では nono-agent.sh が bwrap で同じものを保護する
      unsafe_macos_seatbelt_rules = lib.optionals isDarwin ([
          ''(deny file-write* (regex #"/\.git$"))''
          ''(deny file-write* (regex #"/\.git/(hooks(/|$)|(config|config\.worktree|commondir)$)"))''
          ''(deny file-write* (regex #"/\.git/modules(/|$)"))''
          ''(deny file-write* (regex #"/\.(claude|codex|pi)(/|$)"))''
          ''(deny file-write* (regex #"/hk(\.local)?\.pkl$"))''
        ]
        ++ map (path: ''(deny file-write* (subpath "${dotfilesDir}/${path}"))'') livePaths
        ++ map (path: ''(deny file-write* (literal "${dotfilesDir}/${path}"))'') liveParents);
    };
in {
  xdg.configFile = {
    "nono/config.toml".text =
      # toml
      ''
        [updates]
        check = false
      '';
    "nono/profiles/nono-agent-claude.json".text = mkProfile {
      name = "nono-agent-claude";
      allow = ["$HOME/.local/share/nono-agent/claude"];
      read = [
        "$HOME/.config/claude/themes"
        "${dotfilesDir}/config/claude/mods"
      ];
      allowDomain = [
        "api.anthropic.com"
        "claude.ai"
        "claude.com"
        "platform.claude.com"
      ];
    };
    "nono/profiles/nono-agent-codex.json".text = mkProfile {
      name = "nono-agent-codex";
      allow = ["$HOME/.local/share/nono-agent/codex"];
      allowDomain = openaiDomains;
    };
    "nono/profiles/nono-agent-pi.json".text = mkProfile {
      name = "nono-agent-pi";
      allow = ["$HOME/.local/share/nono-agent/pi"];
      read = map (kind: "${config.xdg.configHome}/pi/${kind}") ["extensions" "skills" "themes"];
      allowDomain = openaiDomains ++ ["pi.dev"];
    };
  };

  # 会話やログイン情報を普段の設定ディレクトリと分け、設定だけを共有する
  xdg.dataFile = {
    "nono-agent/claude/settings.json".source = config.xdg.dataFile."claude-settings/settings.json".source;
    "nono-agent/claude/CLAUDE.md".source = ../../../../config/claude/.CLAUDE.md;
    "nono-agent/claude/rules".source = ../../../../config/claude/rules;
    "nono-agent/claude/skills".source = ../../../../config/claude/skills;
    "nono-agent/claude/themes".source = mkOutOfStoreSymlink "${config.xdg.configHome}/claude/themes";
    "nono-agent/codex/AGENTS.md".source = config.home.file.".config/codex/AGENTS.md".source;
    "nono-agent/codex/pstack-adapter.md".source = config.home.file.".config/codex/pstack-adapter.md".source;
    "nono-agent/claude/session-plugin/.claude-plugin/plugin.json".text = builtins.toJSON {name = "nono-agent-session";};
    "nono-agent/claude/session-plugin/hooks/hooks.json".text = builtins.toJSON {
      hooks.SessionStart = [
        {
          hooks = [
            {
              type = "command";
              # サブエージェントは自分の ID で動くので、メインのセッションを名乗らせない
              command = ''test -z "''${DOTFILES_CLAUDE_SESSION_REF:-}" || jq -r 'select(.agent_id == null) | .transcript_path | strings | select(startswith("/"))' >>"$DOTFILES_CLAUDE_SESSION_REF"'';
              timeout = 5;
            }
          ];
        }
      ];
    };
    "nono-agent/codex/hooks.json".text = config.home.file.".config/codex/hooks.json".text;
  };

  # Codex はフックの承認を hooks.json のパスごとに CODEX_HOME の config.toml へ記録する。
  # 本文は通常環境と同時に変わるので、別の通知を立てず通常環境の案内に続ける
  home.file.".config/codex/hooks.json".onChange = ''
    warnEcho "nono-agent の Codex は承認を別に記録します。nono-agent codex でも対話モードで起動し、フックを承認してください。"
  '';

  home.packages = [
    (pkgs.writeShellApplication {
      name = "nono-agent";
      runtimeInputs = [pkgs.coreutils pkgs.git pkgs.jq pkgs.nono] ++ lib.optionals isLinux [pkgs.bubblewrap pkgs.findutils pkgs.gnused pkgs.perl pkgs.util-linux];
      runtimeEnv = {
        NONO_AGENT_CLAUDE = lib.getExe pkgs.claude-code;
        NONO_AGENT_CODEX = lib.getExe pkgs.codex;
        NONO_AGENT_PI = lib.getExe' pkgs.pi-coding-agent "pi";
        NONO_AGENT_WATCH = "${./nono-agent-watch.pl}";
        NONO_AGENT_DOTFILES = dotfilesDir;
        NONO_AGENT_LIVE_PATHS = lib.concatStringsSep " " livePaths;
      };
      text = builtins.readFile ../../../../pkgs/dc-agent/agent-resume.sh + builtins.readFile ./nono-agent.sh;
    })
  ];
}

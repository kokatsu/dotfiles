{
  pkgs,
  lib,
  config,
  dotfilesDir,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
  flavor = config.catppuccin.flavor;
  p = config.catppuccinLib.palettes.${flavor};
  names = config.catppuccinLib.flavorNames flavor;
  releaseAgeDays = 7;
in {
  home.file =
    {
      ".agent-browser/config.json".text = builtins.toJSON {maxOutput = 20000;};
      ".config/git-graph/models/catppuccin.toml".source = (pkgs.formats.toml {}).generate "git-graph-model.toml" {
        persistence = ["^(master|main|trunk)$" "^(develop|dev)$" "^release.*$" "^hotfix.*$" "^bugfix.*$" "^feature.*$"];
        order = ["^(master|main|trunk)$" "^(hotfix|release).*$" "^(develop|dev)$"];
        terminal_colors = {
          matches = [
            ["^(master|main|trunk)$" ["bright_blue"]]
            ["^(develop|dev)$" ["bright_yellow"]]
            ["^(feature|fork/).*$" ["bright_magenta" "bright_cyan"]]
            ["^release.*$" ["bright_green"]]
            ["^(bugfix|hotfix).*$" ["bright_red"]]
            ["^tags/.*$" ["cyan"]]
          ];
          unknown = ["yellow" "magenta" "bright_cyan" "cyan"];
        };
        svg_colors = {
          matches = [
            ["^(master|main|trunk)$" [p.blue.hex]]
            ["^(develop|dev)$" [p.yellow.hex]]
            ["^(feature|fork/).*$" [p.mauve.hex p.lavender.hex]]
            ["^release.*$" [p.green.hex]]
            ["^(bugfix|hotfix).*$" [p.red.hex]]
            ["^tags/.*$" [p.teal.hex]]
          ];
          unknown = [p.peach.hex p.pink.hex p.sapphire.hex p.sky.hex];
        };
      };
      ".config/gomi/config.yaml".source = (pkgs.formats.yaml {}).generate "gomi-config.yaml" {
        core = {
          trash = {
            strategy = "auto";
            home_fallback = true;
            forbidden_paths = ["/" "/etc" "/usr" "/bin" "/sbin" "/var" "/boot" "/proc" "/sys"];
          };
          restore = {
            confirm = false;
            verbose = true;
          };
          permanent_delete.enable = true;
        };
        ui = {
          density = "spacious";
          preview = {
            syntax_highlight = true;
            colorscheme = names.kebab;
            directory_command = "ls -F -A --color=always";
          };
          style.list_view = {
            cursor = p.mauve.hex;
            selected = p.green.hex;
            filter_match = p.peach.hex;
            filter_prompt = p.blue.hex;
            indent_on_select = false;
          };
          exit_message = "bye!";
          paginator_type = "dots";
        };
        history = {
          include.within_days = 100;
          exclude = {
            files = [".DS_Store"];
            patterns = ["^go\\..*"];
            globs = ["*.jpg"];
            size = {
              min = "0KB";
              max = "10GB";
            };
          };
        };
        logging.enabled = false;
      };
      ".config/bulletty/feeds.opml".source = ../../config/bulletty/feeds.opml;
      ".config/bulletty/feeds-forum.opml".source = ../../config/bulletty/feeds-forum.opml;
      # feeds*.opml だけを feed-watch が読む。bulletty へ import したいが
      # 未読カウントには出したくないフィードはこちらへ置く
      ".config/bulletty/bulletty-only.opml" = {
        enable = pkgs.stdenv.hostPlatform.isLinux;
        source = ../../config/bulletty/bulletty-only.opml;
      };
    }
    # Docker CLI plugins (macOSではOrbStackが管理)
    // lib.optionalAttrs (!isDarwin) {
      ".config/docker/cli-plugins/docker-buildx".source = "${pkgs.docker-buildx}/bin/docker-buildx";
      ".config/docker/cli-plugins/docker-compose".source = "${pkgs.docker-compose}/bin/docker-compose";
    };

  xdg.configFile = {
    # 背景画像とロゴは Git で管理しないため、作業ツリーを直接リンクする
    assets.source = config.lib.file.mkOutOfStoreSymlink "${dotfilesDir}/config/assets";
    "dffy/config".text = ''
      render = md:markdown
      tree-width = 28
      wrap = true
    '';
    "wget/wgetrc".text = ''
      hsts_file = ${config.xdg.stateHome}/wget/hsts
    '';
    "npm/global-npmrc".text = ''
      min-release-age=${toString releaseAgeDays}
      strict-allow-scripts=true
    '';
    "pnpm/config.yaml".source = (pkgs.formats.yaml {}).generate "pnpm-config.yaml" {
      minimumReleaseAge = releaseAgeDays * 24 * 60;
      trustPolicy = "no-downgrade";
      strictDepBuilds = true;
    };
  };

  programs.bun = {
    enable = true;
    enableGitIntegration = false;
    settings.install.minimumReleaseAge = releaseAgeDays * 24 * 60 * 60;
  };
  home.sessionVariables.MISE_MINIMUM_RELEASE_AGE = "${toString releaseAgeDays}d";

  # less と node と wget と python と sqlite3 は状態ファイルの親ディレクトリを作らず、
  # 無ければ書き込みを黙って諦める。
  xdg.stateFile = {
    "less/.keep".text = "";
    "node/.keep".text = "";
    "wget/.keep".text = "";
    "vim/.keep".text = "";
    "python/.keep".text = "";
    "sqlite/.keep".text = "";
  };
}

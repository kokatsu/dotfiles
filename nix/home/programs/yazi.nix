{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: let
  # 配布ファイルは theme.toml 形式で、dark と light を同時に指定できないため flavor に組み直す。
  # tmtheme.xml はプレビューのシンタックスハイライト
  darkStyle =
    if config.tokyonight.style == "day"
    then "night"
    else config.tokyonight.style;
  # 配布ファイルは古い yazi のキー配置なので、yazi 26.9 の配置へ移す。
  # 対応先の無い tab_width、separator_open/close、help.footer は捨てて yazi の既定値に任せる
  migrateTheme = t:
    lib.removeAttrs t ["completion"]
    // {
      mgr = lib.removeAttrs t.mgr ["hovered" "preview_hovered" "tab_active" "tab_inactive" "tab_width"];
      indicator = {
        current = t.mgr.hovered;
        preview = t.mgr.preview_hovered;
      };
      tabs = {
        active = t.mgr.tab_active;
        inactive = t.mgr.tab_inactive;
      };
      status = lib.removeAttrs t.status ["separator_open" "separator_close"];
      cmp = t.completion;
      # rules は name が url に変わり、mime は "**/" で始まる URL 形式で照合する
      filetype.rules = map (r:
        lib.removeAttrs r ["name"]
        // lib.optionalAttrs (r ? name) {url = r.name;}
        // lib.optionalAttrs (r ? mime) {mime = "**/${r.mime}";})
      t.filetype.rules;
      confirm = lib.removeAttrs t.confirm ["content"] // {body = t.confirm.content;};
      help =
        lib.removeAttrs t.help ["on" "run" "footer"]
        // {
          chord = t.help.on;
          action = t.help.run;
        };
    };
  flavorToml = style:
    (pkgs.formats.toml {}).generate "flavor.toml"
    (migrateTheme (builtins.fromTOML (builtins.readFile "${inputs.tokyonight}/extras/yazi/tokyonight_${style}.toml")));
  mkFlavor = style:
    pkgs.runCommand "tokyonight-${style}.yazi" {} ''
      mkdir "$out"
      sed ${config.tokyonightLib.recolorSed} ${flavorToml style} > "$out/flavor.toml"
      cp ${config.tokyonightLib.tmTheme style} "$out/tmtheme.xml"
    '';
  # opener の `for` は WSL と素の Linux を区別できないため、実行時に判定する
  openWithDefaultApp = arg: "if command -v wslview >/dev/null 2>&1; then wslview ${arg}; elif [ \"$(uname)\" = \"Darwin\" ]; then open ${arg}; else xdg-open ${arg}; fi";
in {
  # vendored sources: kokatsu/ansi-preview 865f404,
  # llanosrocas/githead 317d09f (patched: load と bulk-rename を購読)。更新はリポジトリのソースを更新して switch する。
  # ya pkg は使用しない。シェルの yi 関数は既存の functions.zsh が管理する。
  programs.yazi = {
    enable = true;
    settings = {
      mgr = {
        linemode = "size_mtime";
        ratio = [
          1
          3
          4
        ];
        show_hidden = true;
        sort_by = "natural";
        sort_dir_first = true;
      };
      preview = {
        wrap = "yes";
        max_width = 2400;
        max_height = 3600;
      };
      opener = {
        open = [
          {
            run = openWithDefaultApp "%s1";
            desc = "Open";
            orphan = true;
            for = "unix";
          }
        ];
        edit = [
          {
            run = "nvim %s";
            block = true;
            for = "unix";
          }
        ];
      };
      plugin = {
        prepend_previewers = [
          {
            url = "*.ans";
            run = "ansi-preview";
          }
          {
            url = "*.ansi";
            run = "ansi-preview";
          }
        ];
        prepend_fetchers = [
          {
            url = "*";
            run = "git";
            group = "git";
          }
          {
            url = "*/";
            run = "git";
            group = "git";
          }
        ];
      };
    };
    keymap = {
      mgr = {
        prepend_keymap = [
          {
            on = "l";
            run = "plugin smart-enter";
            desc = "Enter directory or open file";
          }
          {
            on = "<Enter>";
            run = "plugin smart-enter";
            desc = "Enter directory or open file";
          }
          {
            on = "f";
            run = "plugin smart-filter";
            desc = "Smart filter";
          }
          {
            on = "F";
            run = "plugin jump-to-char";
            desc = "Jump to the next file starting with a char";
          }
          {
            on = "p";
            run = "plugin smart-paste";
            desc = "Paste into the hovered directory or CWD";
          }
          {
            on = [
              "c"
              "m"
            ];
            run = "plugin chmod";
            desc = "Chmod on selected files";
          }
          {
            on = "=";
            run = "plugin diff";
            desc = "Copy the diff of the selected and hovered file";
          }
          {
            on = "<C-h>";
            run = "hidden toggle";
            desc = "Toggle hidden files";
          }
          {
            on = "T";
            run = "plugin toggle-pane max-preview";
            desc = "Maximize or restore the preview pane";
          }
          {
            on = "S";
            run = "shell '$SHELL' --block";
            desc = "Open shell here";
          }
          {
            on = "e";
            run = "shell '$EDITOR %s' --block";
            desc = "Edit with $EDITOR";
          }
          {
            on = "i";
            run = "shell '\"$HOME/.config/herdr/scripts/path-send-yazi.sh\" %s && ya emit quit'";
            desc = "Insert paths into the herdr pane that opened Yazi";
          }
          {
            on = "b";
            run = "shell '${openWithDefaultApp "%s"}' --orphan";
            desc = "Open with default app";
          }
          {
            on = [
              "g"
              "s"
            ];
            run = "plugin vcs-files";
            desc = "List Git-changed files";
          }
          {
            on = [
              "g"
              "j"
            ];
            run = "shell 'bash \"$HOME/.config/yazi/git-changes.sh\"' --block";
            desc = "Jump to a Git-changed file (fzf)";
          }
          {
            on = "+";
            run = "plugin zoom 1";
            desc = "Zoom in hovered file";
          }
          {
            on = "-";
            run = "plugin zoom -1";
            desc = "Zoom out hovered file";
          }
          {
            on = "H";
            run = "arrow 0vp";
            desc = "Move cursor to the top of viewport";
          }
          {
            on = "M";
            run = "arrow 50vp";
            desc = "Move cursor to the middle of viewport";
          }
          {
            on = "L";
            run = "arrow 100vp";
            desc = "Move cursor to the bottom of viewport";
          }
          {
            on = "<C-o>";
            run = "back";
            desc = "Back to previous directory";
          }
          {
            on = "<C-p>";
            run = "forward";
            desc = "Forward to next directory";
          }
        ];
      };
    };
    theme = {
      flavor = {
        dark = "tokyonight-${darkStyle}";
        light = "tokyonight-day";
      };
    };
    initLua = ../../../.config/yazi/init.lua;
    plugins = {
      ansi-preview = ../../../.config/yazi/plugins/ansi-preview.yazi;
      chmod = pkgs.yaziPlugins.chmod;
      diff = pkgs.yaziPlugins.diff;
      full-border = pkgs.yaziPlugins.full-border;
      git = pkgs.yaziPlugins.git;
      githead = ../../../.config/yazi/plugins/githead.yazi;
      jump-to-char = pkgs.yaziPlugins.jump-to-char;
      smart-enter = pkgs.yaziPlugins.smart-enter;
      smart-filter = pkgs.yaziPlugins.smart-filter;
      smart-paste = pkgs.yaziPlugins.smart-paste;
      toggle-pane = pkgs.yaziPlugins.toggle-pane;
      vcs-files = pkgs.yaziPlugins.vcs-files;
      zoom = pkgs.yaziPlugins.zoom;
    };
    flavors = {
      "tokyonight-${darkStyle}" = mkFlavor darkStyle;
      tokyonight-day = mkFlavor "day";
    };
  };
  xdg.configFile."yazi/git-changes.sh".source = ../../../.config/yazi/git-changes.sh;
}

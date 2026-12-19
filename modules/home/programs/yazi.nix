{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: let
  # Latte はライトなので、暗い背景では Mocha を使う
  darkFlavor =
    if config.catppuccin.flavor == "latte"
    then "catppuccin-mocha"
    else "catppuccin-${config.catppuccin.flavor}";
  # opener の `for` は WSL と素の Linux を区別できないため、実行時に判定する
  openWithDefaultApp = arg: "if command -v wslview >/dev/null 2>&1; then wslview ${arg}; elif [ \"$(uname)\" = \"Darwin\" ]; then open ${arg}; else xdg-open ${arg}; fi";
in {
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
            run = "shell '\"$HOME/.config/terminal/scripts/path-send-yazi.sh\" %s && ya emit quit'";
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
        dark = darkFlavor;
        light = "catppuccin-latte";
      };
    };
    initLua = ../../../config/yazi/init.lua;
    plugins = {
      inherit (inputs) ansi-preview;
      chmod = pkgs.yaziPlugins.chmod;
      diff = pkgs.yaziPlugins.diff;
      full-border = pkgs.yaziPlugins.full-border;
      git = pkgs.yaziPlugins.git;
      # Yazi 26.9.1 は bulk の代わりに bulk-rename を出す。load でも表示を更新する
      githead = pkgs.yaziPlugins.githead.overrideAttrs (old: {
        postPatch =
          (old.postPatch or "")
          + ''
            substituteInPlace main.lua \
              --replace-fail 'ps.sub("bulk", callback)' 'ps.sub("bulk-rename", callback)' \
              --replace-fail '    ps.sub("tab", callback)' $'    ps.sub("tab", callback)\n    ps.sub("load", callback)'
          '';
      });
      jump-to-char = pkgs.yaziPlugins.jump-to-char;
      smart-enter = pkgs.yaziPlugins.smart-enter;
      smart-filter = pkgs.yaziPlugins.smart-filter;
      smart-paste = pkgs.yaziPlugins.smart-paste;
      toggle-pane = pkgs.yaziPlugins.toggle-pane;
      vcs-files = pkgs.yaziPlugins.vcs-files;
      zoom = pkgs.yaziPlugins.zoom;
    };
    flavors = lib.genAttrs ["catppuccin-latte" darkFlavor] (name: "${inputs.yazi-flavors}/${name}.yazi");
  };
  xdg.configFile."yazi/git-changes.sh".source = ../../../config/yazi/git-changes.sh;
}

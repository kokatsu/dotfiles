{
  pkgs,
  lib,
  config,
  isWSL,
  isCI,
  validDotfilesDir,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
  # gitignore 対象のため flake のソースに入らず、作業ツリーから直接リンクする
  backgroundsLua = "${validDotfilesDir}/.config/wezterm/backgrounds.lua";
  inherit (config.tokyonight) style;
  p = config.tokyonightLib.palettes.${style};
  paletteLua = lib.generators.toLua {} ({accent = p.blue.hex;}
    // lib.genAttrs [
      "magenta"
      "purple"
      "red"
      "orange"
      "yellow"
      "green"
      "cyan"
      "blue1"
      "blue"
      "fg"
      "fg_dark"
      "dark5"
      "fg_gutter"
      "bg_highlight"
      "bg"
      "bg_dark"
      "bg_dark1"
    ] (name: p.${name}.hex));
in {
  home = {
    file = {
      ".config/wezterm/background.lua".text = let
        staticContent = builtins.readFile ../../../.config/wezterm/background.static.lua;
      in
        builtins.replaceStrings
        ["__TOKYONIGHT_BG__" "__BASE_OPACITY__"]
        [
          p.bg.hex
          (
            if isDarwin
            then "0.85"
            else "1.0"
          )
        ]
        staticContent;
      ".config/wezterm/colors.lua".text =
        # lua
        ''
          local wezterm = require('wezterm')

          local M = {}

          local color_scheme = 'tokyonight_${style}'

          local recolor = ${lib.generators.toLua {} config.tokyonightLib.recolor}

          local palette = ${paletteLua}

          M.palette = palette

          M.apply_to_config = function(config)
            local scheme = wezterm.color.get_builtin_schemes()[color_scheme]
            for _, key in ipairs({ 'ansi', 'brights' }) do
              for i, c in ipairs(scheme[key]) do
                scheme[key][i] = recolor[c:lower()] or c
              end
            end
            config.color_schemes = { [color_scheme] = scheme }
            config.color_scheme = color_scheme
            config.colors = {
              cursor_bg = palette.blue1,
              cursor_fg = palette.bg,
              cursor_border = palette.blue1,
              compose_cursor = palette.orange,
              split = palette.accent,
              tab_bar = {
                background = palette.bg_dark1,
                new_tab = { bg_color = palette.bg_dark1, fg_color = palette.accent },
                new_tab_hover = { bg_color = palette.fg_gutter, fg_color = palette.accent },
              },
            }
            config.command_palette_bg_color = palette.bg_highlight
            config.command_palette_fg_color = palette.fg
          end

          return M
        '';
      ".config/wezterm/format.lua".source = ../../../.config/wezterm/format.lua;
      ".config/wezterm/keybinds.lua".source = ../../../.config/wezterm/keybinds.lua;
      ".config/wezterm/platform.lua".source = ../../../.config/wezterm/platform.lua;
      ".config/wezterm/wezterm.lua".source = ../../../.config/wezterm/wezterm.lua;
      ".config/wezterm/windows.lua".source = ../../../.config/wezterm/windows.lua;
      ".config/wezterm/backgrounds.lua" = lib.mkIf (!isCI && builtins.pathExists backgroundsLua) {
        source = config.lib.file.mkOutOfStoreSymlink backgroundsLua;
      };
    };

    activation.copyWezTermConfig = lib.mkIf isWSL (lib.hm.dag.entryAfter ["linkGeneration"]
      # bash
      ''
        source ${../../../scripts/windows-profile.sh}
        WIN_PROFILE=$(read_userprofile /mnt/c/Windows/System32/cmd.exe)
        if [[ -n "$WIN_PROFILE" ]] && PROFILE_DIR=$(/usr/bin/wslpath -u "$WIN_PROFILE") && [[ -d "$PROFILE_DIR" ]]; then
          WEZTERM_DIR="$PROFILE_DIR/.config/wezterm"
          SRC_DIR="$HOME/.config/wezterm"
          $DRY_RUN_CMD mkdir -p "$WEZTERM_DIR"
          find -L "$SRC_DIR" -type f -name '*.lua' | while IFS= read -r f; do
            rel="''${f#$SRC_DIR/}"
            dst="$WEZTERM_DIR/$rel"
            $DRY_RUN_CMD mkdir -p "$(dirname "$dst")"
            $DRY_RUN_CMD cp -fL "$f" "$dst"
          done
        fi
      '');
  };
}

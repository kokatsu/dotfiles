{
  lib,
  pkgs,
  inputs,
  ...
}: let
  parseHex = hex: let
    h = builtins.substring 1 6 hex;
  in {
    r = lib.fromHexString (builtins.substring 0 2 h);
    g = lib.fromHexString (builtins.substring 2 2 h);
    b = lib.fromHexString (builtins.substring 4 2 h);
  };

  # 紫系を青寄りに落ち着かせる。OKLCH の明度を保ち、chroma を 0.8 倍、色相を -15° にした値。
  # storm のアクセント色は night と同じ値
  # 配布ファイルや組み込みテーマの紫もこの表で置き換える
  recolor = {
    "#bb9af7" = "#a7a5f0"; # night/storm magenta
    "#9d7cd8" = "#8987d1"; # night/storm purple
    "#c7a9ff" = "#b4b3f9"; # night/storm terminal.magenta_bright
    "#9854f1" = "#796ce7"; # day magenta
    "#7847bd" = "#6058b5"; # day purple
    "#a463ff" = "#8479f4"; # day terminal.magenta_bright
  };

  mkColor = hex: let
    recolored = recolor.${hex} or hex;
  in {
    hex = recolored;
    rgb = parseHex recolored;
  };

  rgbDigits = hex: let
    c = parseHex hex;
  in "${toString c.r};${toString c.g};${toString c.b}";

  # hex と、24bit 色の SGR (38;2;r;g;b / 48;2;r;g;b、LS_COLORS も同じ形) の両方を置き換える
  recolorSed =
    lib.concatStringsSep " " (lib.mapAttrsToList (from: to: "-e 's/${from}/${to}/gI' -e 's/2;${rgbDigits from}\\([^0-9]\\|$\\)/2;${rgbDigits to}\\1/g'")
      recolor);

  toHex2 = n: lib.fixedWidthString 2 "0" (lib.toLower (lib.toHexString n));

  # ratio は 0-100 (fg の比率)。結果は palette の色と同じ形 ({hex, rgb})。
  blend = fg: bg: ratio: let
    mix = c: (fg.rgb.${c} * ratio + bg.rgb.${c} * (100 - ratio)) / 100;
    rgb = {
      r = mix "r";
      g = mix "g";
      b = mix "b";
    };
  in {
    inherit rgb;
    hex = "#${toHex2 rgb.r}${toHex2 rgb.g}${toHex2 rgb.b}";
  };
in {
  options.tokyonight.style = lib.mkOption {
    type = lib.types.enum ["night" "storm" "day"];
    default = "night";
    description = "Tokyo Night の style。day だけがライト";
  };

  options.tokyonightLib = lib.mkOption {
    type = lib.types.attrs;
    readOnly = true;
    default = {
      inherit blend recolor recolorSed;

      recolorFile = name: src:
        pkgs.runCommand name {} ''
          sed ${recolorSed} ${src} > "$out"
        '';

      # bat、yazi のプレビュー、Codex のシンタックスハイライトが使う
      tmTheme = style: let
        name = "tokyonight_${style}.tmTheme";
      in
        pkgs.runCommand name {} ''
          sed ${recolorSed} ${inputs.tokyonight}/extras/sublime/${name} > "$out"
        '';

      # folke/tokyonight.nvim の extras/lua/tokyonight_<style>.lua の値。
      # diff_add と diff_delete は同ファイルの diff.add と diff.delete
      palettes = {
        night = builtins.mapAttrs (_: mkColor) {
          diff_add = "#243e4a";
          diff_delete = "#4a272f";
          bg = "#1a1b26";
          bg_dark = "#16161e";
          bg_dark1 = "#0c0e14";
          bg_float = "#16161e";
          bg_highlight = "#292e42";
          bg_popup = "#16161e";
          bg_search = "#3d59a1";
          bg_sidebar = "#16161e";
          bg_statusline = "#16161e";
          bg_visual = "#283457";
          black = "#15161e";
          blue = "#7aa2f7";
          blue0 = "#3d59a1";
          blue1 = "#2ac3de";
          blue2 = "#0db9d7";
          blue5 = "#89ddff";
          blue6 = "#b4f9f8";
          blue7 = "#394b70";
          border = "#15161e";
          border_highlight = "#27a1b9";
          comment = "#565f89";
          cyan = "#7dcfff";
          dark3 = "#545c7e";
          dark5 = "#737aa2";
          error = "#db4b4b";
          fg = "#c0caf5";
          fg_dark = "#a9b1d6";
          fg_float = "#c0caf5";
          fg_gutter = "#3b4261";
          fg_sidebar = "#a9b1d6";
          green = "#9ece6a";
          green1 = "#73daca";
          green2 = "#41a6b5";
          hint = "#1abc9c";
          info = "#0db9d7";
          magenta = "#bb9af7";
          magenta2 = "#ff007c";
          orange = "#ff9e64";
          purple = "#9d7cd8";
          red = "#f7768e";
          red1 = "#db4b4b";
          teal = "#1abc9c";
          terminal_black = "#414868";
          todo = "#7aa2f7";
          warning = "#e0af68";
          yellow = "#e0af68";
        };
        storm = builtins.mapAttrs (_: mkColor) {
          diff_add = "#2b485a";
          diff_delete = "#52313f";
          bg = "#24283b";
          bg_dark = "#1f2335";
          bg_dark1 = "#1b1e2d";
          bg_float = "#1f2335";
          bg_highlight = "#292e42";
          bg_popup = "#1f2335";
          bg_search = "#3d59a1";
          bg_sidebar = "#1f2335";
          bg_statusline = "#1f2335";
          bg_visual = "#2e3c64";
          black = "#1d202f";
          blue = "#7aa2f7";
          blue0 = "#3d59a1";
          blue1 = "#2ac3de";
          blue2 = "#0db9d7";
          blue5 = "#89ddff";
          blue6 = "#b4f9f8";
          blue7 = "#394b70";
          border = "#1d202f";
          border_highlight = "#29a4bd";
          comment = "#565f89";
          cyan = "#7dcfff";
          dark3 = "#545c7e";
          dark5 = "#737aa2";
          error = "#db4b4b";
          fg = "#c0caf5";
          fg_dark = "#a9b1d6";
          fg_float = "#c0caf5";
          fg_gutter = "#3b4261";
          fg_sidebar = "#a9b1d6";
          green = "#9ece6a";
          green1 = "#73daca";
          green2 = "#41a6b5";
          hint = "#1abc9c";
          info = "#0db9d7";
          magenta = "#bb9af7";
          magenta2 = "#ff007c";
          orange = "#ff9e64";
          purple = "#9d7cd8";
          red = "#f7768e";
          red1 = "#db4b4b";
          teal = "#1abc9c";
          terminal_black = "#414868";
          todo = "#7aa2f7";
          warning = "#e0af68";
          yellow = "#e0af68";
        };
        day = builtins.mapAttrs (_: mkColor) {
          diff_add = "#b7ced5";
          diff_delete = "#dababe";
          bg = "#e1e2e7";
          bg_dark = "#d0d5e3";
          bg_dark1 = "#c1c9df";
          bg_float = "#d0d5e3";
          bg_highlight = "#c4c8da";
          bg_popup = "#d0d5e3";
          bg_search = "#7890dd";
          bg_sidebar = "#d0d5e3";
          bg_statusline = "#d0d5e3";
          bg_visual = "#b7c1e3";
          black = "#b4b5b9";
          blue = "#2e7de9";
          blue0 = "#7890dd";
          blue1 = "#188092";
          blue2 = "#07879d";
          blue5 = "#006a83";
          blue6 = "#2e5857";
          blue7 = "#92a6d5";
          border = "#b4b5b9";
          border_highlight = "#4094a3";
          comment = "#848cb5";
          cyan = "#007197";
          dark3 = "#8990b3";
          dark5 = "#68709a";
          error = "#c64343";
          fg = "#3760bf";
          fg_dark = "#6172b0";
          fg_float = "#3760bf";
          fg_gutter = "#a8aecb";
          fg_sidebar = "#6172b0";
          green = "#587539";
          green1 = "#387068";
          green2 = "#38919f";
          hint = "#118c74";
          info = "#07879d";
          magenta = "#9854f1";
          magenta2 = "#d20065";
          orange = "#b15c00";
          purple = "#7847bd";
          red = "#f52a65";
          red1 = "#c64343";
          teal = "#118c74";
          terminal_black = "#a1a6c5";
          todo = "#2e7de9";
          warning = "#8c6c3e";
          yellow = "#8c6c3e";
        };
      };
    };
  };
}

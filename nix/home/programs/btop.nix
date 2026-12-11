{
  config,
  inputs,
  ...
}: let
  themeName = "tokyonight_${config.tokyonight.style}";
in {
  xdg.configFile."btop/themes/${themeName}.theme".source = "${inputs.tokyonight}/extras/btop/${themeName}.theme";

  programs.btop = {
    enable = true;
    settings = {
      color_theme = themeName;
      theme_background = false;
    };
  };
}

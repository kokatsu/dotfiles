{
  config,
  inputs,
  ...
}: {
  programs.eza.enable = true;
  # programs.eza.theme は YAML を属性として受け取り、Nix には YAML を読む組み込み関数がない
  xdg.configFile."eza/theme.yml".source = "${inputs.tokyonight}/extras/eza/tokyonight_${config.tokyonight.style}.yml";
}

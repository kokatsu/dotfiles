{
  pkgs,
  lib,
  ...
}: let
  # builtins.fromJSON で読むため、.biome.jsonc はコメントなしの JSON にする。
  repositorySettings = builtins.fromJSON (builtins.readFile ../../../.biome.jsonc);
  configFile = (pkgs.formats.json {}).generate "biome-config.json" {
    inherit (repositorySettings) "$schema" linter formatter javascript markdown;
  };
in {
  xdg.configFile."biome".source = pkgs.linkFarm "biome-config-directory" {".biome.jsonc" = configFile;};
  # macOS の Biome グローバル設定は ~/Library/Application Support/biome/ に置く。
  home.file = lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
    "Library/Application Support/biome/.biome.jsonc".source = configFile;
  };
}

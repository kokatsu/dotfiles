{
  config,
  inputs,
  lib,
  pkgs,
  dotfilesDir,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
in {
  imports = [inputs.rex.homeModules.default];

  # GUI アプリは Homebrew の rex-app cask で入れる (modules/darwin/default.nix)。
  # cask も rex CLI を /opt/homebrew/bin に置き、対話シェルではそちらが優先される。
  # terminfo は package から配置されるため、package は null にしない。
  programs.rex = lib.mkIf isDarwin {
    enable = true;
    # ~/.ssh/config は OrbStack が書き換えるため Home Manager では管理しない。
    # ssh guard は `rex terminfo setup` で ~/.ssh/config に追記する。
    sshGuard = false;
  };

  # programs.rex.config は store に置くため switch しないと反映されない。
  # 編集後 `rex config reload` だけで効くよう out-of-store symlink にする。
  xdg.configFile = lib.mkIf isDarwin {
    "rex/init.lua".source = config.lib.file.mkOutOfStoreSymlink "${dotfilesDir}/config/rex/init.lua";
    "rex/plugins/dffy/init.lua".source = "${pkgs.dffy}/share/dffy/rex.lua";
    # Herdr と共有するスクリプトは terminal-scripts.nix が置く
    "rex/scripts/quick-select.sh" = {
      source = ../../../config/rex/scripts/quick-select.sh;
      executable = true;
    };
  };
}

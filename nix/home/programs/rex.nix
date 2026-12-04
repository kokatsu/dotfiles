{
  config,
  inputs,
  lib,
  pkgs,
  validDotfilesDir,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
in {
  imports = [inputs.rex.homeModules.default];

  # GUI アプリは DMG から手動で入れる (自動更新されるため Nix 管理外)。
  # ここではターミナルから使う rex CLI と terminfo だけを入れる。
  programs.rex = lib.mkIf isDarwin {
    enable = true;
    # ~/.ssh/config は OrbStack が書き換えるため Home Manager では管理しない。
    # ssh guard は `rex terminfo setup` で ~/.ssh/config に追記する。
    sshGuard = false;
  };

  # programs.rex.config は store に置くため switch しないと反映されない。
  # 編集後 `rex config reload` だけで効くよう out-of-store symlink にする。
  xdg.configFile."rex/init.lua" = lib.mkIf isDarwin {
    source = config.lib.file.mkOutOfStoreSymlink "${validDotfilesDir}/.config/rex/init.lua";
  };
}

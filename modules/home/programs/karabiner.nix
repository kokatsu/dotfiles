{
  pkgs,
  lib,
  config,
  isCI,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
in {
  home.activation.buildKarabinerConfig = lib.mkIf (isDarwin && !isCI) (
    lib.hm.dag.entryAfter ["writeBoundary"]
    # bash
    ''
      $DRY_RUN_CMD ${pkgs.writeShellApplication {
        name = "apply-karabiner-profile";
        runtimeInputs = [pkgs.jq pkgs.coreutils];
        text = builtins.readFile ../../../pkgs/karabiner-config/apply-karabiner-profile.sh;
      }}/bin/apply-karabiner-profile \
        ${pkgs.karabiner-config}/profile.json \
        "${config.xdg.configHome}/karabiner/karabiner.json"
    ''
  );
}

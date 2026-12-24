# perSystem の pkgs。devShell、wsl-services の check、treefmt (pkl) が使う。
{inputs, ...}: let
  customOverlays = import ../overlays {inherit inputs;};
in {
  perSystem = {system, ...}: {
    _module.args.pkgs = import inputs.nixpkgs {
      inherit system;
      config.allowUnfree = true;
      overlays = [
        # Pkl の format と eval の結果を Home Manager の pkl と揃える
        customOverlays.pkl
        customOverlays.hk
        customOverlays.claude-code
        customOverlays.vulnix-product-names
      ];
    };
  };
}

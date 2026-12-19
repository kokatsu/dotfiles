# `nix flake check` を Home Manager / nix-darwin の入口にする。
{
  inputs,
  lib,
  ...
}: let
  builders = import ./builders.nix {inherit inputs;};
  inherit (builders) customOverlays;
in {
  perSystem = {
    config,
    pkgs,
    system,
    ...
  }: let
    inherit (config.legacyPackages.homes) ci ci-wsl devcontainer;

    neovimPkgs = import inputs.nixpkgs {
      inherit system;
      overlays = [customOverlays.kakehashi customOverlays.lazy-nvim customOverlays.pkl-neovim customOverlays.treesitter-nvim];
    };
  in {
    checks =
      {
        karabiner =
          (import inputs.nixpkgs {
            inherit system;
            overlays = [customOverlays.karabiner-config];
          }).karabiner-config;
        home = ci.activationPackage;
        neovim = neovimPkgs.runCommand "nix-neovim-check" {nativeBuildInputs = [neovimPkgs.neovim];} ''
          export XDG_DATA_HOME=$TMPDIR/data
          export XDG_CACHE_HOME=$TMPDIR/cache
          export XDG_STATE_HOME=$TMPDIR/state
          mkdir -p "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME"
          nvim --headless --clean -l ${../tests/test-nix-neovim.lua} \
            ${neovimPkgs.lazy-nvim} ${neovimPkgs.vimPlugins.blink-cmp} ${neovimPkgs.treesitter-nvim} ${neovimPkgs.pkl-neovim} ${../config/nvim/after}
          nvim --headless --clean -l ${../tests/test-kakehashi.lua} \
            ${neovimPkgs.kakehashi}/bin/kakehashi ${neovimPkgs.kakehashi-config} ${neovimPkgs.kakehashi-grammars} ${../config/nvim/after/lsp/kakehashi.lua}
          touch "$out"
        '';
        # flake check は devShell を通常は評価するだけなので、checks からも参照して
        # CI で開発環境そのものをビルドする。
        dev-shell = config.devShells.default;
      }
      // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
        home-wsl = ci-wsl.activationPackage;
        devcontainer-home = devcontainer.activationPackage;
        wsl-services = import ../checks/wsl-services.nix {
          inherit pkgs;
          inherit (ci-wsl) config;
          plainConfig = ci.config;
        };
      }
      // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
        darwin = (builders.mkDarwinConfig "ci").system;
      };
  };
}

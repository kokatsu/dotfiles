{
  config,
  lib,
  pkgs,
  dotfilesDir,
  ...
}: let
  nvim = ../../../config/nvim;
  liveFiles = ["lazy-lock.json" "lua/plugins/snacks/exclude.lua"];
in {
  xdg.configFile =
    {
      "kakehashi/kakehashi.toml".source = pkgs.kakehashi-config;
      nvim = {
        source = lib.fileset.toSource {
          root = nvim;
          fileset = lib.fileset.difference nvim (lib.fileset.unions (
            map (name: lib.fileset.maybeMissing (nvim + "/${name}")) ([".gitignore"] ++ liveFiles)
          ));
        };
        recursive = true;
      };
    }
    // lib.genAttrs (map (name: "nvim/${name}") liveFiles) (path: {
      source = config.lib.file.mkOutOfStoreSymlink "${dotfilesDir}/config/${path}";
    });
  home = {
    # 親がリンクのままだと Home Manager はチェックアウト内にファイルを書き込む。
    activation.checkNvimDirectory = lib.hm.dag.entryBefore ["checkLinkTargets" "writeBoundary"] ''
      if [[ -L "${config.xdg.configHome}/nvim" ]]; then
        errorEcho "Check where ${config.xdg.configHome}/nvim points. If it links to your dotfiles checkout, unlink it before activating."
        exit 1
      fi
    '';
    packages = [pkgs.neovim];
    file = {
      ".local/share/nvim/nix-plugins/lazy.nvim".source = pkgs.lazy-nvim;
      ".local/share/nvim/nix-plugins/blink.cmp".source = pkgs.vimPlugins.blink-cmp;
      ".local/share/nvim/nix-plugins/nvim-treesitter".source = pkgs.treesitter-nvim;
      ".local/share/nvim/nix-plugins/pkl-neovim".source = pkgs.pkl-neovim;
    };
  };
}

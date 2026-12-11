{
  config,
  lib,
  pkgs,
  validDotfilesDir,
  ...
}: let
  nvim = ../../../.config/nvim;
  liveFiles = ["lazy-lock.json" "lua/plugins/snacks/exclude.lua" "snippets"];
in {
  xdg.configFile =
    {
      "kakehashi/kakehashi.toml".source = pkgs.kakehashi-config;
      "nvim/lua/utils/recolor.lua".text = "return ${lib.generators.toLua {} config.tokyonightLib.recolor}\n";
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
      source = config.lib.file.mkOutOfStoreSymlink "${validDotfilesDir}/.config/${path}";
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
    sessionVariables.RUBY_LSP_COMMAND = "${pkgs.ruby-lsp}/bin/ruby-lsp";
    file = {
      ".local/share/nvim/nix-plugins/fff.nvim".source = pkgs.vimPlugins.fff-nvim;
      ".local/share/nvim/nix-plugins/lazy.nvim".source = pkgs.lazy-nvim;
      ".local/share/nvim/nix-plugins/blink.cmp".source = pkgs.vimPlugins.blink-cmp;
      ".local/share/nvim/nix-plugins/nvim-treesitter".source = pkgs.treesitter-nvim;
      ".local/share/nvim/nix-plugins/pkl-neovim".source = pkgs.pkl-neovim;
    };
  };
}

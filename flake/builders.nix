# hosts.nix と checks.nix が共有する、Home Manager と nix-darwin の構成の組み立て
{inputs}: let
  inherit (inputs) nixpkgs home-manager catppuccin nix-darwin self;
  inherit (nixpkgs) lib;

  customOverlays = import ../overlays {inherit inputs;};

  homePkgs = system:
    import nixpkgs {
      inherit system;
      config.allowUnfree = true;
      overlays = builtins.attrValues customOverlays;
    };
in rec {
  inherit customOverlays;

  mkHomeConfig = {
    system,
    username,
    # out-of-store symlink が指すチェックアウトの実パス
    dotfilesDir ?
      (
        if lib.hasSuffix "-darwin" system
        then "/Users"
        else "/home"
      )
      + "/${username}/dotfiles",
    isCI ? false,
    isWSL ? false,
  }:
    home-manager.lib.homeManagerConfiguration {
      pkgs = homePkgs system;
      modules = [
        ../modules/home
        catppuccin.homeModules.catppuccin
        inputs.nix-index-database.homeModules.nix-index
      ];
      extraSpecialArgs = {
        inherit inputs self username isCI isWSL dotfilesDir;
        isDevcontainer = false;
      };
    };

  # .devcontainer でエージェントの設定を配置する構成 (modules/devcontainer/home.nix)
  mkDevcontainerHome = system:
    home-manager.lib.homeManagerConfiguration {
      pkgs = homePkgs system;
      modules = [
        ../modules/devcontainer/home.nix
        catppuccin.homeModules.catppuccin
      ];
      extraSpecialArgs = {
        inherit inputs;
        # devcontainer.json の workspaceFolder
        dotfilesDir = "/workspaces/dotfiles";
        isDevcontainer = true;
      };
    };

  mkCIConfig = isWSL: system:
    mkHomeConfig {
      inherit system isWSL;
      username = "ci";
      isCI = true;
      dotfilesDir = "/tmp/dotfiles";
    };

  mkDarwinConfig = username:
    nix-darwin.lib.darwinSystem {
      system = "aarch64-darwin";
      modules = [../modules/darwin];
      specialArgs = {
        inherit inputs username;
      };
    };
}

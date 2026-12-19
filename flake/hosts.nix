{
  inputs,
  lib,
  ...
}: let
  builders = import ./builders.nix {inherit inputs;};

  hosts = {
    mac = {
      system = "aarch64-darwin";
      username = "kokatsu";
    };
    wsl = {
      system = "x86_64-linux";
      username = "kokatsu";
      isWSL = true;
    };
  };
in {
  flake = {
    # macOS (nix-darwin: システム設定 + Homebrew のみ)
    # ユーザー環境 (packages / dotfiles) は Linux と同じく standalone の
    # homeConfigurations で管理する。darwin-rebuild から分離することで、
    # Nix パッケージの日常更新に Homebrew の upgrade を巻き込まない。
    darwinConfigurations.mac = builders.mkDarwinConfig hosts.mac.username;

    homeConfigurations = lib.mapAttrs (_: builders.mkHomeConfig) hosts;
  };

  # テストと CI が評価する system ごとの構成。
  # homeConfigurations は system 名前空間を持たないので、ここに置いて手元の system で評価させる
  perSystem = {system, ...}: {
    legacyPackages.homes = {
      ci = builders.mkCIConfig false system;
      ci-wsl = builders.mkCIConfig true system;
      devcontainer = builders.mkDevcontainerHome system;
    };
  };
}

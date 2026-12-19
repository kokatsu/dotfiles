# 隣の windows-profile.sh を読むので、ディレクトリごと store に置いて実行する
{
  lib,
  writeShellApplication,
  runtimeShell,
  coreutils,
}: let
  src = lib.fileset.toSource {
    root = ../..;
    fileset = ./.;
  };
in
  writeShellApplication {
    name = "status-dir";
    runtimeInputs = [coreutils];
    text = ''exec ${runtimeShell} ${src}/pkgs/status-dir/status-dir "$@"'';
  }

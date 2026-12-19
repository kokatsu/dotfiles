# 隣の agent-resume.sh と dc-agent-session.sh を読むので、ディレクトリごと store に置いて実行する
{
  lib,
  writeShellApplication,
  runtimeShell,
}: let
  src = lib.fileset.toSource {
    root = ../..;
    fileset = ./.;
  };
in
  writeShellApplication {
    name = "dc-agent";
    text = ''exec ${runtimeShell} ${src}/pkgs/dc-agent/dc-agent "$@"'';
  }

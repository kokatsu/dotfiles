# 隣の helper を読むので、リポジトリと同じ配置で store に置いて実行する
{
  lib,
  writeShellApplication,
  runtimeShell,
  coreutils,
  curl,
  gh,
  jq,
  nodejs_24,
  util-linux,
  yq-go,
  status-dir,
}: let
  src = lib.fileset.toSource {
    root = ../..;
    fileset = lib.fileset.unions [./. ../../scripts/require-node-main.ts];
  };
in
  writeShellApplication {
    name = "feed-watch";
    runtimeInputs = [coreutils curl gh jq nodejs_24 util-linux yq-go status-dir];
    text = ''exec ${runtimeShell} ${src}/pkgs/feed-watch/feed-watch "$@"'';
  }

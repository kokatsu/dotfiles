# 隣の windows-watch.sh と C# のソース、status-dir の windows-profile.sh を読むので、
# リポジトリと同じ配置で store に置いて実行する
{
  lib,
  writeShellApplication,
  runtimeShell,
  util-linux,
}: let
  src = lib.fileset.toSource {
    root = ../..;
    fileset = lib.fileset.unions [./. ../status-dir/windows-profile.sh];
  };
in
  writeShellApplication {
    name = "ime-watch";
    # 常駐プロセスを setsid で端末から切り離す
    runtimeInputs = [util-linux];
    text = ''exec ${runtimeShell} ${src}/pkgs/ime-watch/ime-watch "$@"'';
  }

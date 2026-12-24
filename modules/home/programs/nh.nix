# 参考: https://zenn.dev/trifolium/articles/ed53f1a6ebbbf8
{config, ...}: let
  cleanArgs = ["--keep-since" "30d" "--keep-one"];
  # Determinate Nix の nix はユーザーのプロファイルではなくここにある。
  # systemd と launchd の既定の PATH には入らないので、渡さないと nh が nix を見つけられず失敗する。
  path = "/nix/var/nix/profiles/default/bin:/usr/bin:/bin";
in {
  programs.nh = {
    enable = true;
    # WSL の仮想ディスクの空きは、Windows 側のドライブの実際の空きを反映しない。
    # 空き容量を見て動く Determinate Nix の自動 GC だけに頼らず、週次の GC も実行する。
    clean = {
      enable = true;
      dates = "weekly";
      extraArgs = cleanArgs;
    };
  };

  systemd.user.services.nh-clean.Service.Environment = ["PATH=${path}"];
  launchd.agents.nh-clean.config = {
    EnvironmentVariables.PATH = path;
    # launchd は失敗しても痕跡を残さないので出力をファイルに落とす
    StandardOutPath = "${config.home.homeDirectory}/Library/Logs/nh-clean.log";
    StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/nh-clean.log";
  };
}

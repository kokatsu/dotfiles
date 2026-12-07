{
  isWSL,
  lib,
  pkgs,
  ...
}: {
  programs.gh = {
    enable = true;
    extensions = [pkgs.gh-stack];
    # 認証は引き続き git/config.local で管理する。
    gitCredentialHelper.enable = false;
    settings =
      {
        aliases.co = "pr checkout";
      }
      # bin/wsl-open escapes & for cmd.exe
      // lib.optionalAttrs isWSL {browser = "wsl-open";};
  };
}

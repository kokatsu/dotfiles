# CC_STATUSLINE_THEME は modules/home/default.nix の sessionVariables で flavor 連動
{inputs}: {
  cc-statusline = _final: prev: let
    ccStatuslinePkgs = inputs.cc-statusline.packages.${prev.stdenv.hostPlatform.system};
  in {
    inherit (ccStatuslinePkgs) cc-statusline;
  };
}

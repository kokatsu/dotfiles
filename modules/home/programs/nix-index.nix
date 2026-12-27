_: {
  # nix-index-database は既定でフルサイズの DB も有効にする。comma は専用の小型 DB を使う。
  programs.nix-index.enable = false;
  programs.nix-index-database.comma.enable = true;
}

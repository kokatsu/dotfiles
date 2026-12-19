# クリップボードの画像を PNG にしてリポジトリ内に保存し、devcontainer の Claude Code にパスで渡す。
# macOS は /usr/bin/osascript で取り出すため、変換の依存は Linux だけに付ける
{
  lib,
  stdenv,
  writeShellApplication,
  coreutils,
  git,
  imagemagick,
  wl-clipboard,
}:
writeShellApplication {
  name = "save-clipboard-image";
  runtimeInputs = [coreutils git] ++ lib.optionals (!stdenv.hostPlatform.isDarwin) [imagemagick wl-clipboard];
  text = builtins.readFile ./save-clipboard-image;
}

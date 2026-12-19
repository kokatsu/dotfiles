# CI の hash 検証用マニフェスト。
# binary-releases.nix の mkBinaryRelease 製パッケージを attrNames で自動収集し、
# 各パッケージの passthru.hashTargets (全プラットフォームの url + 現在の hash) を
# JSON で公開する。`.github/workflows/pr.yml` の verify ステップが
# `nix eval --json .#lib.hashUpdateManifest` で読み取り、汎用ループで照合する。
# 新しい binary ツールを追加しても、ここと CI の編集は不要 (overlay 定義だけで完結)。
# 標準の lib 出力に置き、flake check の unknown-output 警告を出さない。
{
  inputs,
  lib,
  ...
}: let
  # binary-releases.nix の overlay 群は nixpkgs (prev) のみに依存し相互依存も
  # ないため、他の input を巻き込まず最小構成で評価できる。
  binaryReleaseOverlays = import ../overlays/binary-releases.nix;
  manifestPkgs = import inputs.nixpkgs {
    system = "x86_64-linux";
    config.allowUnfree = true;
    overlays = builtins.attrValues binaryReleaseOverlays;
  };
in {
  flake.lib.hashUpdateManifest =
    lib.genAttrs (builtins.attrNames binaryReleaseOverlays) (n: manifestPkgs.${n}.hashTargets);
}

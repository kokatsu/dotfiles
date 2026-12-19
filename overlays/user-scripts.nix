# pkgs/ のユーザー向けスクリプト。定義は各ディレクトリの package.nix にある
{
  user-scripts = final: prev:
    prev.lib.genAttrs [
      "daily"
      "dc-agent"
      "dc-tabs"
      "disk-watch"
      "feed-watch"
      "flake-outdated"
      "herdr-peer"
      "ime-watch"
      "memo"
      "pstack-codex-seat"
      "save-clipboard-image"
      "status-dir"
      "status-watch"
      "wsl-open"
    ] (name: final.callPackage ../pkgs/${name}/package.nix {});
}

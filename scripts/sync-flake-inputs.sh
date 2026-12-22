#!/usr/bin/env bash
# Renovate が flake.nix の URL を書き換えた input だけ flake.lock を更新し、
# <base> の flake.lock から参照先が変わった input を extra_packages に出力する。
#
# Usage: bash scripts/sync-flake-inputs.sh <base> <github_output_path>

set -euo pipefail

nix flake lock

# 先行するステップの nix コマンドも flake.lock を更新しうるので、実行前の作業ツリーとは比べない
extra=$(git show "$1:flake.lock" | jq -r --slurpfile new flake.lock '
  def refs: .nodes as $n | $n[.root].inputs | map_values(strings | $n[.].original);
  refs as $old
  | [$new[0] | refs | to_entries[] | select(.value != $old[.key]) | [.key, .value.ref // empty] | join(" ")]
  | join(", ")')
echo "extra_packages=$extra" >>"$2"

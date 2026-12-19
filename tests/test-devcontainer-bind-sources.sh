#!/usr/bin/env bash
set -euo pipefail

repo_root=$(git rev-parse --show-toplevel)
checkout=$(mktemp -d)
trap 'rm -rf -- "$checkout"' EXIT

# 手元だけのファイルが無い、clone 直後の状態で試す
git -C "$repo_root" checkout-index --all --prefix="$checkout/"
cp "$repo_root/.devcontainer/"{ensure-bind-sources.sh,devcontainer.json} "$checkout/.devcontainer/"
"$checkout/.devcontainer/ensure-bind-sources.sh" >/dev/null

# .git の中は clone が作る
# shellcheck disable=SC2016
sources=$(sed -nE 's|^ *"source=\$\{localWorkspaceFolder\}/([^,]+),.*|\1|p' "$checkout/.devcontainer/devcontainer.json" | grep -v '^\.git/')
[[ -n $sources ]]
while IFS= read -r source; do
  [[ -e $checkout/$source ]] || {
    echo "bind source is missing on a fresh checkout: $source" >&2
    exit 1
  }
done <<<"$sources"
echo 'devcontainer bind sources: all present on a fresh checkout'

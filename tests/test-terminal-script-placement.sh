#!/usr/bin/env bash
set -eEuo pipefail
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"
trap 'report_failure "$LINENO"' ERR

# Rex、WezTerm、Yazi が呼ぶスクリプトと、それらが読む lib.sh などが herdr.nix なしでも
# 配置されることを確かめる。herdr.nix を disabledModules で外した構成を評価する
repo_root=$(git rev-parse --show-toplevel)

# モジュールは flake のソースを store にコピーしたパスで読み込まれるので、外すパスも outPath から作る
# shellcheck disable=SC2016 # ${flake.outPath} は Nix の式
placed=$(nix eval --impure --raw --expr '
  let
    flake = builtins.getFlake (toString '"$repo_root"');
    home = flake.legacyPackages.${builtins.currentSystem}.homes.ci.extendModules {
      modules = [{disabledModules = ["${flake.outPath}/modules/home/programs/herdr.nix"];}];
    };
  in
    builtins.concatStringsSep "\n" (map (file: file.target) (builtins.attrValues home.config.home.file))')

expect_placed() {
  if ! grep -qxF "$2" <<<"$placed"; then
    echo "$1: $2 is not placed without herdr.nix" >&2
    exit 1
  fi
}

# Rex は scripts と rex_scripts に名前をつないで呼ぶ。Rex を配置するのは macOS だけ
if [[ $(uname) == Darwin ]]; then
  rex_targets=$(grep -oE "\\b(rex_scripts|scripts) \\.\\. '[^']+'" "$repo_root/config/rex/init.lua" |
    sed -E "s/^rex_scripts \\.\\. '(.*)'$/.config\\/rex\\/scripts\\/\\1/; s/^scripts \\.\\. '(.*)'$/.config\\/terminal\\/scripts\\/\\1/" | sort -u)
  [[ $(wc -l <<<"$rex_targets") -eq 9 ]]
  while IFS= read -r target; do
    expect_placed 'Rex' "$target"
  done <<<"$rex_targets"
fi

# shellcheck disable=SC2016 # $HOME は参照先の文字列
while IFS= read -r target; do
  expect_placed 'WezTerm and Yazi' "${target#\$HOME/}"
done < <(grep -ohE '\$HOME/\.config/terminal/scripts/[A-Za-z0-9_-]+\.sh' \
  "$repo_root/config/wezterm/wezterm.lua" "$repo_root/modules/home/programs/yazi.nix" | sort -u)

# macOS の realpath は -m を持たないので、.. を自前で畳む
normalize() {
  local IFS=/ part out=()
  for part in $1; do
    case $part in
    '' | .) ;;
    ..) unset 'out[${#out[@]}-1]' ;;
    *) out+=("$part") ;;
    esac
  done
  printf '%s\n' "${out[*]}"
}

# 配置したスクリプトが $(dirname "$0") から読むファイルも、同じ階層に配置されている
while IFS= read -r target; do
  [[ $target == .config/terminal/scripts/* || $target == .config/rex/scripts/* ]] || continue
  source_file=$repo_root/config/${target#.config/}
  if [[ ! -f $source_file ]]; then
    echo "No source for $target at $source_file" >&2
    exit 1
  fi
  # shellcheck disable=SC2016 # $(dirname "$0") は参照元の文字列
  while IFS= read -r relative; do
    resolved=$(normalize "$(dirname "$target")/$relative")
    expect_placed "$target" "$resolved"
  done < <({ grep -oE '\$\(dirname "\$0"\)/[^"]+' "$source_file" || true; } | sed 's|^$(dirname "$0")/||')
done <<<"$placed"

# Herdr から移したスクリプトを古い場所で呼ぶ参照が残っていない
moved='(lib|copy-claude-response|copy-last-output|paste-clipboard-image|path-pick-fzf|pick-agent-path|prompt-pick|send-agent-command|status-open|open-in-nvim|path-send-yazi|quick-select)\.sh'
if git -C "$repo_root" grep -nE "herdr/scripts/$moved" -- ':!.kokatsu'; then
  echo 'A moved script is still referenced at .config/herdr/scripts' >&2
  exit 1
fi

echo 'terminal script placement tests passed'

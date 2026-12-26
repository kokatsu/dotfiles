# ------------------------------------------------------------------------------
# WSL Detection (cached)
# ------------------------------------------------------------------------------

if [[ -f /proc/version ]] && read -r _v < /proc/version && [[ "$_v" == *[Mm]icrosoft* ]]; then
  _IS_WSL=1
else
  _IS_WSL=0
fi

# ------------------------------------------------------------------------------
# Aliases
# ------------------------------------------------------------------------------

# ast-grep: Linux では util-linux の sg(switch-group) と衝突するため alias で上書き
# https://ast-grep.github.io/guide/quick-start.html#linux
alias sg='ast-grep'

# ------------------------------------------------------------------------------
# WSL
# ------------------------------------------------------------------------------

if (( _IS_WSL )); then
  export BROWSER="wsl-open"

  # /mnt/c は 9p 経由で遅い。PATH に並ぶと zsh のコマンドハッシュと mise hook-env
  # (プロンプトごとに実行) が遅れ、コマンド名の補完には DLL なども並ぶ。
  # PowerShell は起動が遅いが、PATH にあると Claude Code の /copy がそれを使う
  path=(${path:#/mnt/c/*})
  alias clip.exe=/mnt/c/Windows/System32/clip.exe explorer.exe=/mnt/c/Windows/explorer.exe
  # alias だと補完が効かず、PATH に置くと wezterm-integration.sh がプロンプトのたびに起動する
  function wezterm() { '/mnt/c/Program Files/WezTerm/wezterm.exe' "$@" }
  export WEZTERM_HOSTNAME="$(< /proc/sys/kernel/hostname)"
fi

# https://github.com/wezterm/wezterm/issues/5503
# https://github.com/wezterm/wezterm/issues/5503#issuecomment-2600490028
function precmd_wsl() {
  if (( _IS_WSL )); then
    # zsh は HOSTNAME を設定しない (HOST のみ) ため、上で求めた WEZTERM_HOSTNAME を使う。
    # herdr 内では OSC 7 は herdr で止まり WezTerm に届かない。herdr は host が空か
    # localhost でない URI を捨て、ワークスペース名 (ウィンドウタイトル) が起動時の cwd のまま残る。
    # herdr はパスをパーセントデコードするため % をエスケープする
    local host=$WEZTERM_HOSTNAME dir=$PWD
    if [[ ${HERDR_ENV:-} == 1 ]]; then
      host=
      dir=${PWD//\%/%25}
    fi
    printf "\033]7;file://%s%s\033\\" "${host}" "${dir}"
  fi
}

autoload -U add-zsh-hook
add-zsh-hook precmd precmd_wsl

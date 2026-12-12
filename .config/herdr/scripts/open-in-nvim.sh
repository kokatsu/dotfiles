#!/bin/bash
# WezTerm の open-uri (ファイルパスのクリック) から呼ばれ、herdr の同じタブの nvim か新規タブの nvim で開く
# 使い方:
#   open-in-nvim.sh --resolve-only <path>
#     フォーカス中のペインの cwd で絶対パスを解決して出力し、エディタやタブは開かない
#   open-in-nvim.sh --existing-only <path> [line]
#     同じタブの nvim がちょうど 1 つならそこで開いて exit 0。同じタブに nvim がなく、
#     ファイルが実在すれば herdr-nvim のサイドバーで開いて exit 0。それ以外は exit 1 し、stdout の
#     1 行目に <絶対パス>\t<cwd>\t<workspace>、2 行目以降に nvim が複数あるときの候補 <ソケット>\t<ラベル> を出す
#   open-in-nvim.sh --new-tab --cwd <cwd> --workspace <workspace> <絶対パス> [line]
#   open-in-nvim.sh --server <ソケット> --cwd <cwd> --workspace <workspace> <絶対パス> [line]
#     指定の nvim で開き、開けなければ新規タブで開く
# WezTerm からはフォーカス中の herdr ペインの cwd が見えないため、このスクリプトで相対パスを解決する
# Rex の popup から呼ぶときは REX_ORIGIN_BLOCK のウィンドウを同じタブとみなし、workspace には起動元ブロックを入れる

set -euo pipefail

mode='' server='' cwd='' workspace=''
while [[ ${1:-} == --* ]]; do
  case $1 in
  --existing-only | --new-tab | --resolve-only)
    mode=${1#--}
    shift
    ;;
  --server)
    mode=server server=$2
    shift 2
    ;;
  --cwd)
    cwd=$2
    shift 2
    ;;
  --workspace)
    workspace=$2
    shift 2
    ;;
  *)
    echo "open-in-nvim: unknown option: $1" >&2
    exit 2
    ;;
  esac
done
file=$1
line=${2:-}

# 失敗時に E492 などを出しても exit 0 になるため、stdout が ok かで判定する。
# stdin が端末 (herdr の popup から呼ばれたとき) だと、nvim は結果の前に端末の
# 初期化シーケンスを stdout へ書くので、stdin を /dev/null にする
open_in() {
  local quote="''"
  [[ $(nvim --server "$1" --remote-expr \
    "[execute('edit ${line:++$line }' .. fnameescape('${file//\'/$quote}')), 'ok'][1]" 2>/dev/null </dev/null) == ok ]]
}

new_tab() {
  local pane
  if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
    # The Rex client does not follow the server to a tab the CLI opened, so only the focus would move
    # off the origin. Keep it there; the new tab shows in the sidebar
    rex run -s "$workspace" --focus=false --cwd "$cwd" -- nvim ${line:++$line} "$file" >/dev/null
    return
  fi
  pane=$(herdr tab create --workspace "$workspace" --cwd "$cwd" --focus | jq -r '.result.root_pane.pane_id')
  # 先頭の空白で履歴に残さず (hist_ignore_space)、exec で nvim 終了時にタブごと閉じる
  herdr pane run "$pane" " exec nvim ${line:++$line }$(printf '%q' "$file")"
}

case $mode in
new-tab)
  new_tab
  exit
  ;;
server)
  open_in "$server" || new_tab
  exit
  ;;
esac

if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
  workspace=$REX_ORIGIN_BLOCK
  cwd=${REX_ORIGIN_CWD:?REX_ORIGIN_CWD is not set}
  same_tab=$(rex api call -s "$workspace" session.view | jq -r --arg b "$workspace" '
    .windows[] | [.. | objects | select(has("block_id")) | .block_id] | select(index($b)) | unique[]')
  nvim_pids() {
    rex block call process -s "$1" -b "$1" | jq -r '.foreground | select(.name == "nvim") | .pid'
  }
else
  panes=$(herdr pane list)
  focused=$(jq -ce '.result.panes[] | select(.focused)' <<<"$panes")
  cwd=$(jq -er '.foreground_cwd // .cwd' <<<"$focused")
  workspace=$(jq -r '.workspace_id' <<<"$focused")
  tab=$(jq -r '.tab_id' <<<"$focused")
  same_tab=$(jq -r --arg tab "$tab" '.result.panes[] | select(.tab_id == $tab) | .pane_id' <<<"$panes")
  nvim_pids() {
    herdr pane process-info --pane "$1" |
      jq -r '.result.process_info.foreground_processes[] | select(.name == "nvim") | .pid'
  }
fi

[[ $file == /* ]] || file="$cwd/$file"

if [[ $mode == resolve-only ]]; then
  printf '%s\n' "$file"
  exit 0
fi

# 同じタブの nvim ごとに RPC ソケットを 1 行ずつ集める
# Neovim 0.12 の RPC サーバーは TUI ではなく子の --embed プロセスの pid でソケットを作る
sockets=()
while read -r p; do
  [[ -n $p ]] || continue
  # for の中で $() を展開すると失敗が set -e に届かないので、先に代入する
  pids=$(nvim_pids "$p")
  for pid in $pids; do
    embed=$(pgrep -P "$pid" -f 'nvim --embed') || continue
    # ソケットの場所は :h serverstart() の規則に従う (macOS には XDG_RUNTIME_DIR がない)
    for s in ${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp/}nvim.$USER/*}/nvim."$embed".0; do
      [[ -S $s ]] && sockets+=("$s")
    done
  done
done <<<"$same_tab"

if ((${#sockets[@]} == 1)) && open_in "${sockets[0]}"; then
  exit
fi

# herdr 0.9.5 は OSC 8 以外の地の文のパスを link handler へ渡さないため、herdr-nvim の
# open-link をクリック時と同じ環境変数で直接呼ぶ。file:// にしておくと空白や日本語を
# 含むパスも herdr-nvim 側の percent-decode で元に戻る
if [[ -z ${REX_ORIGIN_BLOCK:-} ]] && ((${#sockets[@]} == 0)) && [[ -f $file ]] &&
  HERDR_PLUGIN_CLICKED_URL="file://$(jq -rn --arg p "$file" '$p | @uri | gsub("%2F"; "/")')${line:+:$line}" \
    HERDR_PANE_ID=$(jq -r '.pane_id' <<<"$focused") HERDR_TAB_ID=$tab HERDR_WORKSPACE_ID=$workspace \
    herdr-nvim open-link </dev/null; then
  exit
fi

printf '%s\t%s\t%s\n' "$file" "$cwd" "$workspace"
if ((${#sockets[@]} > 1)); then
  for s in "${sockets[@]}"; do
    label=$(nvim --server "$s" --remote-expr \
      "(empty(bufname()) ? '[No Name]' : expand('%:~:.')) .. '  ' .. fnamemodify(getcwd(), ':~')" 2>/dev/null </dev/null) || continue
    printf '%s\t%s\n' "$s" "$label"
  done
fi
exit 1

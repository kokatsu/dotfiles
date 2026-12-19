#!/bin/bash
# 起動元ペインの Claude Code / Codex / Pi の応答に出たパスと編集したファイルを fzf で選び、コピーするか Neovim で開く。
# 画面上で折り返されたパスは WezTerm のクリックでは断片しか拾えないため、
# 折り返す前の文章が残っている会話ログから拾う。
# Enter / Ctrl-y: 選んだパスをクリップボードへコピー (複数なら改行区切り) / Ctrl-o: カーソル行を Neovim で開く
#
#   pick-agent-path.sh --edited
#     エージェントが編集したファイルだけから選ぶ
#   pick-agent-path.sh --list <claude|codex|pi> <ログ>
#     実在するパスを新しい応答から順に "<絶対パス>\t<行>\t<表示名>" で出力し (行はない場合は空)、
#     応答に出ていない編集したファイルを新しい順に続ける。PICK_AGENT_EDITS があれば編集したファイルだけを出す

set -euo pipefail

command -v jq >/dev/null || {
  printf '%s\n' 'jq が見つかりません' >&2
  exit 3
}

# 応答 1 つの文章から候補を拾う。Markdown リンクはリンク先だけを取り、表示名は拾わない
# (表示名の app.py:7 が cwd の別の app.py に当たるため)。/ も拡張子もない名前
# (justfile など) は、地の文の単語が同名のディレクトリに当たらないよう、
# バッククォート内に限って拾う。
# 地の文のパスは日本語を含みうるので、空白と区切り記号までをひとまとめに取る。
# 文字種で切ると src/日本語.ts の src/ のような断片が実在チェックを通ってしまう。
# 後ろに続く助詞 (foo.sh を の「を」) は、外した残りが拡張子か行番号で終わるときだけ外す。
# 強調の * は前後だけ外す。区切り文字にすると lib/*.ts が lib/ の断片になる
# shellcheck disable=SC2016
candidates='
def link: "\\[[^\\]\\n]*\\]\\((?:<([^>\\n]+)>|([^)\\s]+))\\)";
def token: "[^\\s`\"'"'"'()<>\\[\\]{},;|、。，．「」『』（）【】]+";
def ext: "\\.[A-Za-z0-9]+(?::[0-9]+(?:-[0-9]+)?){0,2}$";
def trim_tail: sub("(?:[.:*]|[^\\x00-\\x7F])+$"; "") as $t | if $t | test(ext) then $t else . end;
. as $text
| ($text | gsub(link; " ")) as $rest
| [
  ($text | scan(link) | .[0] // .[1]),
  ($rest | scan("`(" + token + ")`") | .[0]),
  ($rest | scan(token) | select(contains("/") or contains(".")) | sub("^\\*+"; "") | sub("\\*+$"; "") | trim_tail | sub("[.:]+$"; "") | select(test("/") or test(ext)))
]
| .[]
| capture("^(?<path>.+?)(?::(?<line>[0-9]+)(?:-[0-9]+)?)?(?::[0-9]+)?$")
| select(.path | test("[^/.~]"))'

list_paths() {
  local replies='' edited
  if [[ -z ${PICK_AGENT_EDITS:-} ]]; then
    replies=$(list_rows replies "$@") || return
  fi
  edited=$(list_rows edits "$@") || return
  awk -F'\t' '!NF { next } NR == FNR { listed[$1]; print; next } !($1 in listed)' \
    <(printf '%s\n' "$replies") <(printf '%s\n' "$edited")
}

# shellcheck disable=SC2016
list_rows() {
  local kind=$1 agent=$2 log=$3 responses
  # 応答ごとに [cwd, 文章] を古い順に出す。書き込み途中の行で全体が止まらないよう、
  # JSON として読めない行は飛ばす
  case "$agent" in
  claude)
    responses='inputs | fromjson? // empty
      | select(.type == "assistant" and (.isSidechain | not) and (.isApiErrorMessage | not))
      | .cwd as $cwd | .message.content[]? | select(.type == "text") | [$cwd, .text]'
    ;;
  codex)
    # Codex は cwd を先頭の session_meta にしか持たない
    responses='reduce (inputs | fromjson? // empty) as $r ({cwd: null, out: []};
      if $r.type == "session_meta" then .cwd = $r.payload.cwd
      elif $r.type == "response_item" and $r.payload.role == "assistant" then
        .cwd as $cwd
        | .out += [$r.payload.content[]? | select(.type == "output_text") | [$cwd, .text]]
      else . end) | .out[]'
    ;;
  pi)
    responses='first(inputs | fromjson? | select(.type == "session") | .cwd | strings) as $cwd
      | inputs | fromjson? // empty
      | select(.type == "message" and .message.role == "assistant")
      | .message.content[]? | select(.type == "text") | [$cwd, .text]'
    ;;
  *) return 1 ;;
  esac
  local rows
  # shellcheck disable=SC2016
  rows='.[0] as $cwd | .[1] | cands | [$cwd, .path, (.line // "")]'
  if [[ $kind == edits ]]; then
    responses=$(edits "$agent")
    rows='.[0:2] + [""]'
  fi
  local cwd path line abs display
  jq -nrR "def cands: $candidates; [$responses] | reverse[] | $rows | join(\"\\u001f\")" "$log" |
    awk '!seen[$0]++' |
    # TAB は IFS で連続が 1 つにまとまり、空の列が消えるので、空白でない区切りを使う
    while IFS=$'\x1f' read -r cwd path line; do
      case "$path" in
      /*) abs=$path ;;
      "~"/*) abs=$HOME/${path#"~/"} ;;
      *) abs=${cwd%/}/${path#./} ;;
      esac
      [[ -e "$abs" ]] || continue
      display=$(display_path "$abs" "$cwd")
      # コンテナでは、ホストがマウントを引く前にリンクを解いておく。共有ディレクトリの
      # リンクがマウントの外を指すと、ホストではホストの別のファイルを指すため
      if [[ -n ${DOTFILES_PICK_REALPATH:-} ]]; then
        abs=$(realpath -- "$abs" 2>/dev/null) || continue
      fi
      printf '%s\t%s\t%s\n' "$abs" "$line" "$display${line:+:$line}"
    done |
    awk -F'\t' '!seen[$1 FS $2]++'
}

# 編集したファイルごとに [cwd, パス] を古い順に出す。jq のフィルタを返す。
# 呼び出しの ID で成功の結果を照らし合わせ、失敗した編集と結果のない (承認待ちや中断した) 編集を除く
# shellcheck disable=SC2016
edits() {
  case "$1" in
  claude)
    printf '%s' '[inputs | fromjson? // empty] as $all
      | [$all[] | select(.type == "user") | .message.content[]?
        | select(.type == "tool_result" and .is_error != true) | .tool_use_id] as $done
      | $all[] | select(.type == "assistant") | .cwd as $cwd | .message.content[]?
      | select(.type == "tool_use" and (.name | IN("Edit", "MultiEdit", "Write", "NotebookEdit")))
      | select(.id | IN($done[]))
      | [$cwd, (.input.file_path // .input.notebook_path // empty)]'
    ;;
  codex)
    printf '%s' 'reduce (inputs | fromjson? // empty) as $r ({cwd: null, out: []};
      if $r.type == "session_meta" then .cwd = $r.payload.cwd
      elif $r.type == "event_msg" and $r.payload.type == "item_completed"
        and $r.payload.item.type == "FileChange" and $r.payload.item.status == "completed" then
        .cwd as $cwd | .out += [$r.payload.item.changes | to_entries[] | [$cwd, (.value.move_path // .key)]]
      else . end) | .out[]'
    ;;
  pi)
    # Pi はプロンプトの @ を付けたままパスを渡すことがある
    printf '%s' '[inputs | fromjson? // empty] as $all
      | first($all[] | select(.type == "session") | .cwd | strings) as $cwd
      | [$all[] | select(.type == "message" and .message.role == "toolResult" and .message.isError != true)
        | .message.toolCallId] as $done
      | $all[] | select(.type == "message" and .message.role == "assistant")
      | .message.content[]? | select(.type == "toolCall" and (.name | IN("edit", "write")))
      | select(.id | IN($done[]))
      | [$cwd, ((.arguments.path // .arguments.file_path // empty) | sub("^@"; ""))]'
    ;;
  esac
}

display_path() {
  local path=${1#"${2%/}"/}
  case "$path" in
  "$HOME" | "$HOME"/*) path="~${path#"$HOME"}" ;;
  esac
  printf '%s' "$path"
}

codex_log() {
  local id=$1 cwd=$2 codex_home=$3 log
  for log in "$codex_home"/sessions/*/*/*/rollout-*-"$id".jsonl; do
    if [[ $(jq -nrR 'first(inputs | fromjson? // empty | select(.type == "session_meta") | .payload.cwd)' "$log") == "$cwd" ]]; then
      printf '%s\n' "$log"
      return
    fi
  done
}

# Herdr の agent_session は共有 app-server で起動元ペインに結び付かない。
# タイトルで照合し、別のディレクトリで開いた同名スレッドを除く。
codex_sessions() {
  local title=$1 cwd=$2 codex_home=$3 id updated name
  [[ -n "$title" && -f "$codex_home/session_index.jsonl" ]] || return 0
  jq -nrR --arg title "$title" '
    reduce (inputs | fromjson? // empty) as $r ({}; .[$r.id] = $r) | .[]
    | select(.thread_name == $title or
        ($title | test("(\\.\\.\\.|…)$")) and
        (.thread_name | startswith($title | sub("(\\.\\.\\.|…)$"; ""))))
    | [.id, .updated_at, .thread_name] | @tsv' "$codex_home/session_index.jsonl" |
    while IFS=$'\t' read -r id updated name; do
      if [[ -n $(codex_log "$id" "$cwd" "$codex_home") ]]; then
        printf '%s\t%s\t%s\n' "$id" "$updated" "$name"
      fi
    done
}

# 探索権限がない場合も -f は偽になる。ENOENT のときだけログの未作成として扱う。
require_session_file() {
  [[ -f "$1" ]] && return 0
  if [[ $(LC_ALL=C stat -L -- "$1" 2>&1) == *': No such file or directory' ]]; then
    exit 4
  fi
  # FIFO などを読むと止まる
  exit 3
}

shopt -s nullglob
codex_home=${CODEX_HOME:-$HOME/.codex}
case "${1:-}" in
--list)
  list_paths "$2" "$3"
  exit
  ;;
--codex-sessions)
  codex_sessions "$2" "$3" "$codex_home"
  exit
  ;;
--codex-paths)
  log=$(codex_log "$2" "$3" "$codex_home")
  if [[ -n "$log" ]]; then
    list_paths codex "$log"
  fi
  exit
  ;;
--container-paths)
  token=$3
  [[ $token =~ ^[0-9a-f]{32}$ ]] || exit 3
  ref="/tmp/herdr-path-picker-$token/session"
  require_session_file "$ref"
  log=$(<"$ref")
  [[ "$log" == /*.jsonl ]] || exit 3
  require_session_file "$log"
  list_paths "$2" "$log" || exit 3
  exit
  ;;
--preview)
  if [[ ${4:-} == container ]]; then
    printf '%s\n' 'コンテナ内のパスです。Enter でコピーできます。'
    exit
  fi
  if [[ -d "$2" ]]; then
    eza --tree --level=2 --color=always "$2"
  elif [[ -n "$3" ]]; then
    bat --color=always --style=numbers --highlight-line "$3" \
      --line-range "$((${3} > 10 ? ${3} - 10 : 1)):" "$2"
  else
    bat --color=always --style=numbers "$2"
  fi
  exit
  ;;
esac

if [[ ${1:-} == --edited ]]; then
  export PICK_AGENT_EDITS=1
fi

# shellcheck source=config/terminal/scripts/lib.sh
source "$(dirname "$0")/lib.sh"
active_pane_id=${REX_ORIGIN_BLOCK:-${HERDR_ACTIVE_PANE_ID:?HERDR_ACTIVE_PANE_ID is not set}}

# Rex が控える Pi の再開コマンド (pi --agent-dir <dir> --session <id>) から会話ログを引く。
# 新しい Pi は最初のやり取りまでコマンドを報告しないので、そのときは何も出さない
rex_pi_log() {
  local id dir logs
  IFS=$'\t' read -r id dir < <(rex block call program_resume_records -s "$1" -b "$1" | jq -r '
    first(.records[]?.command | select(.[0] == "pi")) | . as $c
    | [index("--session"), index("--agent-dir")] as [$s, $d]
    | select($s) | [$c[$s + 1], (if $d then $c[$d + 1] else "" end)] | @tsv') || return 0
  [[ $id =~ ^[0-9a-zA-Z-]+$ ]] || return 0
  logs=("${dir:-${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}}"/sessions/*/*_"$id".jsonl)
  ((${#logs[@]})) && printf '%s\n' "${logs[0]}"
}

# popup はスクリプトの終了と同時に閉じ、herdr の通知だけでは閉じた理由を見落とすので、
# 理由を popup に出してキー入力を待つ
explain() {
  printf '%s\n' "$@"
  printf '\n何かキーを押すと閉じます'
  read -rsn1 || true
  exit 0
}

# Rex にはペインのエージェントも dc-agent のトークンもないので、devcontainer は Herdr だけで扱う
if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
  pane='{}'
  agent=$(pane_agent "$active_pane_id") || agent=''
  cwd=${REX_ORIGIN_CWD:-}
else
  pane=$("$herdr_bin" pane get "$active_pane_id") || pane='{}'
  agent=$(jq -r '.result.pane.agent // ""' <<<"$pane")
  cwd=$(jq -r '.result.pane.foreground_cwd // .result.pane.cwd // ""' <<<"$pane")
fi
workspace='' searched=()
picker=(bash "$0")
# dc-agent のトークンは SIGKILL で終わるとペインに残るので、報告した dc-agent が今もこのペインの
# foreground にいるときだけコンテナのエージェントとみなす
dc_agent_pid=$(jq -r '.result.pane.tokens.dc_agent_pid // ""' <<<"$pane")
is_dc_agent=false
if [[ -n "$agent" && -n "$dc_agent_pid" ]]; then
  process_info=$("$herdr_bin" pane process-info --pane "$active_pane_id") ||
    explain "ペインのプロセス情報を取得できません"
  is_dc_agent=$(jq -er --arg pid "$dc_agent_pid" '
    .result.process_info.foreground_processes | select(type == "array")
    | any(.[]; .pid | tostring == $pid) | tostring' <<<"$process_info") ||
    explain "ペインのプロセス情報を取得できません"
fi
if [[ "$is_dc_agent" == true ]]; then
  workspace=$cwd
  [[ -n "$workspace" ]] || explain "devcontainer の作業ディレクトリが見つかりません"
  config=$(devcontainer read-configuration --workspace-folder "$workspace" 2>/dev/null | jq -er '
    [.workspace.workspaceFolder, .configuration.configFilePath.fsPath]
    | select(all(type == "string" and . != "")) | join("\u001f")') ||
    explain "devcontainer の設定を読めません"
  IFS=$'\x1f' read -r cwd config_file <<<"$config"
  # 会話ログを読むコンテナとマウントを引くコンテナを 1 つの ID に揃える
  container=$(docker ps -q --filter "label=devcontainer.local_folder=$workspace" \
    --filter "label=devcontainer.config_file=$config_file") ||
    explain "devcontainer のコンテナを探せません"
  container=${container%%$'\n'*}
  [[ -n "$container" ]] || explain "devcontainer のコンテナが動いていません"
  picker=(devcontainer exec --workspace-folder "$workspace" --container-id "$container"
    env DOTFILES_PICK_REALPATH=1 ${PICK_AGENT_EDITS:+PICK_AGENT_EDITS=1} bash -s --)
  # Compose の構成は read-configuration が workspaceMount を返さず、ワークスペースの上に
  # 別の場所や volume をマウントすることもあるので、実際のマウントを深い順に並べて引く
  # --tmpfs のマウント先は Mounts には現れない
  mounts=$(docker inspect "$container" | jq -r '
    .[0] | (.Mounts // []) + [(.HostConfig.Tmpfs // {} | keys[]) | {Destination: .}]
    | sort_by(.Destination | length) | reverse[]
    | [.Destination, (if .Type == "bind" then .Source else "" end)] | join("\u001f")') ||
    explain "devcontainer のマウントを読めません"
fi
case "$agent" in
claude | pi)
  if [[ -n "$workspace" ]]; then
    token=$(jq -r '.result.pane.tokens.path_picker_session // ""' <<<"$pane")
    [[ -n "$token" ]] || explain "devcontainer のセッションが未登録です" "dc-agent から起動し直してください"
    paths=$("${picker[@]}" --container-paths "$agent" "$token" <"$0") || {
      if [[ $? == 4 ]]; then
        explain "セッションの会話ログが見つかりません" "workspace: $workspace"
      fi
      explain "devcontainer のセッションの会話ログを取得できません"
    }
    searched=("workspace: $workspace")
  elif [[ "$agent" == claude ]]; then
    if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
      session_id=$(claude_session "$active_pane_id") || session_id=''
    else
      # agent_session は SessionStart フックが報告する
      session_id=$(jq -r '.result.pane.agent_session.value // ""' <<<"$pane")
    fi
    logs=()
    [[ -n "$session_id" ]] && logs=("${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/projects/*/"$session_id".jsonl)
    ((${#logs[@]})) || explain "セッションの会話ログが見つかりません" "session: ${session_id:-(未報告)}"
    paths=$(list_paths claude "${logs[0]}")
    searched=("session: $session_id")
  else
    if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
      log=$(rex_pi_log "$active_pane_id") || log=''
    else
      log=$(jq -r '.result.pane.agent_session | select(.agent == "pi" and .kind == "path") | .value' <<<"$pane")
    fi
    [[ "$log" == /*.jsonl && -f "$log" ]] || explain "セッションの会話ログが見つかりません"
    paths=$(list_paths pi "$log")
    searched=("log: $log")
  fi
  ;;
codex)
  if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
    title=$(rex block call title -s "$active_pane_id" -b "$active_pane_id" | jq -r '.title // ""') || title=''
  else
    title=$(jq -r '.result.pane.terminal_title_stripped // ""' <<<"$pane")
  fi
  sessions=$("${picker[@]}" --codex-sessions "$title" "$cwd" <"$0" | sort -t $'\t' -k2,2r) ||
    explain "Codex のセッションを取得できません"
  if [[ -z "$sessions" ]]; then
    explain "タイトルと同じ名前の Codex のセッションが見つかりません" "title: ${title:-(なし)}" "cwd: $cwd"
  fi
  session=${sessions%%$'\t'*}
  if [[ "$sessions" == *$'\n'* ]]; then
    session=$(fzf --delimiter '\t' --with-nth 2,3 --no-sort \
      --header '同じ名前のセッションが複数あります' <<<"$sessions") || true
    session=${session%%$'\t'*}
    [[ -z "$session" ]] && exit 0
  fi
  paths=$("${picker[@]}" --codex-paths "$session" "$cwd" <"$0") ||
    explain "Codex の応答からパスを取得できません"
  searched=("session: $session" "cwd: $cwd")
  ;;
*)
  explain "Claude Code / Codex / Pi のペインではありません"
  ;;
esac

if [[ -z "$paths" ]]; then
  if [[ -n ${PICK_AGENT_EDITS:-} ]]; then
    explain "エージェントが編集したファイルがありません" "${searched[@]}"
  fi
  explain "応答に出たパスも編集したファイルも見つかりません" "${searched[@]}"
fi

# bind mount の中のパスはホストで開いたりコピーしたりできるようホストのパスに直し、
# それ以外 (volume、マウント外、ホストでマウント元の外へ出るリンク) には 4 列目に container を付ける
if [[ -n "$workspace" ]]; then
  host_paths=''
  while IFS= read -r row; do
    abs=${row%%$'\t'*}
    mapped=$'\tcontainer'
    while IFS=$'\x1f' read -r dst src; do
      if [[ "$abs" == "$dst" || "$abs" == "$dst/"* ]]; then
        host=$src${abs#"$dst"}
        if [[ -n "$src" ]] && resolved=$(realpath -- "$host" 2>/dev/null) &&
          root=$(realpath -- "$src" 2>/dev/null) && [[ "$resolved" == "$root" || "$resolved" == "$root/"* ]]; then
          line=${row#*$'\t'}
          line=${line%%$'\t'*}
          row=$host$'\t'$line$'\t'$(display_path "$host" "$workspace")${line:+:$line}
          mapped=''
        fi
        break
      fi
    done <<<"$mounts"
    host_paths+=$row$mapped$'\n'
  done <<<"$paths"
  paths=${host_paths%$'\n'}
fi

# fzf のキャンセル (exit 130) を set -e で落とさず、空選択として扱う
self=$(printf '%q' "$0")
preview="$self --preview {1} {2} {4}"
# WSL では fzf の共通設定が Ctrl-y に行全体のコピーを割り当てているので上書きする。
# --expect は選択済みの行を返すので、Ctrl-o は選択を外してカーソル行だけを返す
out=$(fzf --multi --delimiter '\t' --with-nth 3 --no-sort \
  --bind 'ctrl-y:accept,ctrl-o:clear-multi+print(ctrl-o)+accept' \
  --header 'Enter: コピー / Ctrl-o: Neovim で開く / Tab: 複数選択' \
  --preview "$preview" \
  --preview-window=right:60% <<<"$paths") || true
# 候補が絞り込みで消えた状態の Ctrl-o は、キー名だけを返す
[[ -z "$out" || "$out" == ctrl-o ]] && exit 0

if [[ "$out" != ctrl-o$'\n'* ]]; then
  copied=$(awk -F'\t' '{ print $1 ($2 == "" ? "" : ":" $2) }' <<<"$out")
  printf '%s' "$copied" | copy_to_clipboard
  notify "パスをコピーしました" "$copied"
  exit 0
fi

chosen=${out#*$'\n'}
# 行が空のとき、IFS の TAB は連続を 1 つにまとめて列がずれるので read で分けない
abs=${chosen%%$'\t'*}
line=${chosen#*$'\t'}
line=${line%%$'\t'*}

if [[ -n "$workspace" && $(cut -f4 <<<"$chosen") == container ]]; then
  explain "ホストから開けないコンテナ内のパスです" "Enter でパスをコピーできます"
fi

open_in_nvim="$(dirname "$0")/open-in-nvim.sh"
result=$(bash "$open_in_nvim" --existing-only "$abs" "$line") && exit 0
# 1 行目は "<絶対パス>\t<cwd>\t<workspace>"。--server と --new-tab は cwd と workspace を
# 取り直さず、ここで渡した値でタブを作る
IFS=$'\t' read -r abs cwd workspace <<<"$(head -n 1 <<<"$result")"
if [[ -z "${workspace:-}" ]]; then
  notify "Neovim で開けませんでした" "$abs"
  exit 1
fi
target=new-tab
sockets=$(tail -n +2 <<<"$result")
if [[ -n "$sockets" ]]; then
  target=$({
    printf 'new-tab\t新規タブで開く\n'
    printf '%s\n' "$sockets"
  } | fzf --delimiter '\t' --with-nth 2 --no-sort \
    --header '同じタブに nvim が複数あります') || true
  target=${target%%$'\t'*}
  [[ -z "$target" ]] && exit 0
fi
if [[ "$target" == new-tab ]]; then
  args=(--new-tab)
else
  args=(--server "$target")
fi
exec bash "$open_in_nvim" "${args[@]}" --cwd "$cwd" --workspace "$workspace" "$abs" "$line"

#!/bin/bash
# 各 herdr スクリプトから source して使う (単体で実行しない)

herdr_bin=${HERDR_BIN_PATH:-herdr}

# Rex から呼ぶときは rex/init.lua が起動元ペインを REX_ORIGIN_BLOCK に、その cwd を
# REX_ORIGIN_CWD に入れて渡す。以下の関数はこれの有無で Herdr と Rex を切り替える

origin_pane() { printf '%s' "${REX_ORIGIN_BLOCK:-${HERDR_ACTIVE_PANE_ID:?HERDR_ACTIVE_PANE_ID is not set}}"; }
cd_origin() { cd "${REX_ORIGIN_CWD:-${HERDR_ACTIVE_PANE_CWD:?HERDR_ACTIVE_PANE_CWD is not set}}" || exit; }

notify() {
  if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
    # Rex には Lua からもトーストを出す手段がない
    osascript -e 'on run argv' -e 'display notification (item 2 of argv) with title (item 1 of argv)' \
      -e 'end run' "$1" "${2:-}" >/dev/null 2>&1 || true
    return
  fi
  "$herdr_bin" notification show "$1" ${2:+--body "$2"} --sound none >/dev/null 2>&1 || true
}

# ペインのエージェント名 (claude / codex / pi) を出力する。エージェントでなければ空。
# 空の応答や想定外の JSON は、エージェントでないペインと取り違えないよう失敗にする
pane_agent() {
  local out
  if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
    # Rex はペインのエージェントを持たないため、前面のプロセスで判定する。
    # Nix の pi ランチャーは node を exec するので、プロセス名ではなく argv0 を見る
    out=$(rex block call process -s "$1" -b "$1") || return
    jq -er '.foreground | objects | .argv0 // .name | strings | select(. != "") | split("/") | last |
      if IN("claude", "codex", "pi") then . else "" end' <<<"$out"
    return
  fi
  out=$(pane_agent_state "$1") || return
  printf '%s\n' "${out%%$'\t'*}"
}

# ペインの Claude Code のセッション ID を出力する。Claude Code でなければ空
claude_session() {
  if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
    rex block call program_resume_records -s "$1" -b "$1" |
      jq -r 'first(.records[]?.command | select(.[0] == "claude") | .[(index("--resume") // empty) + 1]) // empty'
    return
  fi
  # agent_session は SessionStart フック (config/herdr/hooks/report-agent-session.sh) が報告する
  "$herdr_bin" pane get "$1" |
    jq -r 'select(.result.pane.agent == "claude") | .result.pane.agent_session.value // empty'
}

# ペインの前面で名前 $2 のプロセスが動いていれば成功する
pane_runs() {
  if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
    rex block call process -s "$1" -b "$1" | jq -e --arg name "$2" '.foreground.name == $name' >/dev/null
    return
  fi
  "$herdr_bin" pane process-info --pane "$1" 2>/dev/null |
    jq -e --arg name "$2" 'any(.result.process_info.foreground_processes[]; .name == $name)' >/dev/null
}

# 折り返しを戻した直近約 1000 行を、行末の空白を削って出力する
pane_read() {
  if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
    rex capture -s "$1" -b "$1" --unwrap --trim | tail -n 1000 | sed 's/[[:space:]]*$//'
    return
  fi
  "$herdr_bin" pane read "$1" --source recent-unwrapped --lines 1000 --format text
}

pane_send_text() {
  if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
    rex send -s "$1" -b "$1" -- "$2"
    return
  fi
  "$herdr_bin" pane send-text "$1" "$2"
}

pane_send_key() {
  if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
    rex send-key -s "$1" -b "$1" "$2"
    return
  fi
  "$herdr_bin" pane send-keys "$1" "$2"
}

# Claude Code に割り当てたキー (claude-code.nix の keybindings.json)
# shellcheck disable=SC2034 # source したスクリプトが使う
claude_copy_key=alt+7
# shellcheck disable=SC2034
claude_clear_key=alt+8

# 「エージェント名<TAB>状態 (idle / working / blocked など)」を出力する。エージェントでなければ
# 名前は空、状態を取得できなければ状態が空になる。Herdr は名前と状態を同じ応答から読み、
# 確かめている間にエージェントが入れ替わっても両者が食い違わないようにする
pane_agent_state() {
  local agent state out
  if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
    agent=$(pane_agent "$1") || return
    # 状態を報告していなければ records が空になり、確認待ちかどうか分からないので空にする。
    # Claude Code / Codex / Pi は起動後すぐに報告する
    if ! out=$(rex block call program_status -s "$1" -b "$1") ||
      ! state=$(jq -er '.records[0].state | strings' <<<"$out"); then
      state=''
    fi
    printf '%s\t%s\n' "$agent" "$state"
    return
  fi
  out=$("$herdr_bin" pane get "$1") || return
  # シェルのペインは agent を持たず agent_status が unknown になる。agent がないのに
  # blocked などを返す応答は、エージェントのペインと取り違えないよう失敗にする
  jq -er '.result.pane | objects | select(.agent_status | type == "string") |
    select((.agent == null and .agent_status == "unknown") or (.agent | type == "string" and length > 0)) |
    "\(.agent // "")\t\(.agent_status)"' <<<"$out"
}

# 入力を送る直前に、ペインにまだエージェント $2 がいて、確認待ちでないことを確かめる。
# 確認待ちのエージェントへの入力は確認画面への回答になり、エージェントが終了していれば
# シェルへの入力になる。Herdr の agent prompt もこの 2 つを確かめてから書き込む。
# 確かめられなければ通知して失敗する
ensure_agent_ready() {
  local info agent state
  info=$(pane_agent_state "$1") || info=''
  agent=${info%%$'\t'*} state=${info#*$'\t'}
  if [[ "$agent" != "$2" ]]; then
    notify "起動元ペインのエージェントが見つかりません"
    return 1
  fi
  if [[ -z "$state" ]]; then
    notify "エージェントの状態を取得できません"
    return 1
  fi
  if [[ "$state" == blocked ]]; then
    notify "エージェントが確認待ちです"
    return 1
  fi
}

# エージェントの入力欄に $2 を入れて送信する。入力欄に書きかけがあれば一緒に送信されるが、
# 画面を読まずにそれを知る手段はない。Claude Code なら直後の Esc で取り消せる
agent_prompt() {
  if [[ -n ${REX_ORIGIN_BLOCK:-} ]]; then
    # Herdr の agent prompt と同じく、複数行が途中の改行で送信されないよう bracketed paste で囲み、
    # 取り込みを待ってから Enter を送る。先に Enter が届くと改行として入力欄に残る
    rex send -s "$1" -b "$1" -- $'\e[200~'"$2"$'\e[201~' && sleep 0.3 && rex send-key -s "$1" -b "$1" enter
    return
  fi
  "$herdr_bin" agent prompt "$1" "$2"
}

# ホストは macOS と WSL だけ。wsl-open は PowerShell の Constrained Language Mode を
# 避けるため wslview を置き換えたもので、macOS にも入るので uname で分ける
open_url() {
  if [[ $(uname -s) == Darwin ]]; then
    /usr/bin/open "$1"
  else
    wsl-open "$1"
  fi
}

copy_to_clipboard() {
  if [[ $(uname -s) == Darwin ]]; then
    # Rex のアクションから起動すると LANG がなく、pbcopy は UTF-8 の非 ASCII を含む入力で
    # クリップボードを空にする
    LC_CTYPE=UTF-8 pbcopy
  else
    xsel -ib
  fi
}

# 標準入力の改行区切りのパスを、送信先のエージェント ($1、なしは空) に合わせた形で出力する。
# Codex CLI と Pi は入力欄で "@" を打つと内蔵のファイル検索が開くため "@" を付けない。
# $PWD 配下のパスは $PWD からの相対パスにする
format_paths() {
  local agent=$1 p payload=""
  # 最終行が改行で終わらない場合にも読み取れるよう `|| [[ -n "$p" ]]` を付ける
  while IFS= read -r p || [[ -n "$p" ]]; do
    [[ -z "$p" ]] && continue
    [[ $p == / ]] || p=${p%/}
    case "$p" in
    "$PWD") p=. ;;
    "$PWD"/*) p=${p#"$PWD"/} ;;
    esac
    case "$agent" in
    claude) payload+="@${p} " ;;
    codex | pi) payload+="${p} " ;;
    # シェルなど: コマンド引数としてそのまま使えるようクォートする
    *) payload+="$(printf '%q' "$p") " ;;
    esac
  done
  printf '%s' "$payload"
}

# 標準入力の改行区切りのパスを、起動元ペインのエージェントに合わせた形で送る。
# herdr は 1 キー = 1 コマンド固定で bind 時点の振り分けができないため、送信時に判定する
send_paths() {
  local pane_id=$1 agent payload
  if ! agent=$(pane_agent "$pane_id"); then
    notify "ペイン情報を取得できません"
    return 1
  fi
  payload=$(format_paths "$agent")
  [[ -n "$payload" ]] || return 0
  if [[ -n "$agent" ]]; then
    ensure_agent_ready "$pane_id" "$agent" || return 1
  fi
  pane_send_text "$pane_id" "$payload"
}

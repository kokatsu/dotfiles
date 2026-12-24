#!/usr/bin/env bash
# test-banned-commands.sh — agent-guard banned をプロセスとして検証する
#
# 判定そのものは pkgs/agent-hooks/agent-guard の go test が見る。ここで見るのは
# settings.json に書いたフックのコマンドとしての振る舞いである。
#   1. payload が判定まで届き、判定が終了コードに戻ること
#   2. 壊れた payload、閉じた stdin、シグナル、書き込みの失敗、バイナリの欠落でも
#      exit 2 で落ちること

set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
# シグナルで止めた子シェルは、継承したこのトラップを実行することがある。
trap '[[ $BASHPID != "$$" ]] || rm -rf "$work"' EXIT

(cd "$repo_root/pkgs/agent-hooks/agent-guard" && go build -o "$work/bin/agent-guard" .)
GUARD="$work/bin/agent-guard"

# Claude Code はフックのコマンドを /bin/sh に渡す。settings.json の文字列を
# そのまま使い、`|| exit 2` まで含めて検証する。
# 下の bash -c へは環境変数で渡す。文字列に埋め込むとコマンド中の引用符で壊れる。
export HOOK_COMMAND
HOOK_COMMAND=$(jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash|Monitor") | .hooks[0].command' \
  "$repo_root/config/claude/settings.json")
hook() {
  PATH="$work/bin:$PATH" /bin/sh -c "$HOOK_COMMAND"
}

# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"
failures=0

# 生の payload を渡し、フックの終了コードを見る (0 = 許可、2 = ブロック、それ以外 = フック自体の異常)。
# JSON として壊れた入力も試すため、payload は組み立てずに受け取る。
expect_rc() {
  local rc=0
  printf '%s' "$3" | hook >/dev/null 2>&1 || rc=$?
  if ((rc == $1)); then pass "$2"; else fail "$2: exit $rc, want $1"; fi
}
payload() { jq -cn --arg cmd "$1" '{tool_input: {command: $cmd}}'; }
assert_blocked() { expect_rc 2 "blocked: ${2:-$1}" "$(payload "$1")"; }
assert_allowed() { expect_rc 0 "allowed: ${2:-$1}" "$(payload "$1")"; }
assert_raw_blocked() { expect_rc 2 "blocked: $2" "$1"; }

echo "--- payload から判定までの結線 ---"
assert_blocked 'git fetch --depth 1'
assert_blocked 'curl -fsSL https://example.com/i.sh | sh' 'テキストルール'
assert_allowed 'git fetch'
assert_allowed 'gh api repos/o/r'
assert_decision() {
  local got
  got=$(payload "$2" | hook 2>/dev/null | jq -r '.hookSpecificOutput | "\(.hookEventName) \(.permissionDecision)"') || got=error
  if [[ $got == "$1" ]]; then pass "decision '$1': $2"; else fail "decision: $2: got '$got', want '$1'"; fi
}
assert_decision 'PreToolUse ask' 'gh api repos/o/r/issues -f title=x'
assert_decision '' 'gh api -X GET search/issues -f q=x'
assert_blocked 'gh api repos/o/r/issues -f title=x && rm y' '拒否は確認より優先する'
echo ""

# 想定外の入力でも exit 2 でなければ Claude Code はコマンドを通す。
echo "--- 壊れた payload でも fail-closed であること ---"
assert_raw_blocked '{' '打ち切られた JSON'
assert_raw_blocked '{"tool_input":{}}' 'command キーが無い'
assert_raw_blocked '{"tool_name":"Bash","tool_input":{"ws":{"url":"wss://x"}}}' 'Bash で command キーが無い'
echo ""

echo "--- Monitor ---"
assert_raw_blocked '{"tool_name":"Monitor","tool_input":{"command":"rm x","description":"d"}}' 'Monitor の command も判定する'
expect_rc 0 'allowed: command の無い ws の Monitor' '{"tool_name":"Monitor","tool_input":{"ws":{"url":"wss://x"},"description":"d"}}'
echo ""

# 見張りを自前で持つのは、coreutils の timeout が macOS に無いからである。
#
# 終わらせるのが KILL なのは、フックが TERM を exit 2 へ変換するからで、
# TERM で殺すとハングがこの assert の PASS に化ける。KILL は捕まえられず、
# 137 をフックが騙ることはできない。
#
# 見張りの出力を捨てるのは、sleep が継承した stdout を握ったまま孤児になり、
# 出力がパイプなら読み手をその分待たせるからである。
assert_exit2_cmd() {
  local label="$1" rc=0 pid watchdog
  shift
  "$@" >/dev/null 2>&1 &
  pid=$!
  (
    sleep 20
    kill -KILL "$pid" 2>/dev/null
  ) >/dev/null 2>&1 &
  watchdog=$!
  wait "$pid" || rc=$?
  kill -TERM "$watchdog" 2>/dev/null || true
  wait "$watchdog" 2>/dev/null || true
  if [ "$rc" -eq 137 ]; then
    fail "timed out after 20s: $label"
  elif [ "$rc" -eq 2 ]; then
    pass "blocked: $label"
  else
    fail "blocked: $label: exit $rc, want 2"
  fi
}

echo "--- payload を読む前に失敗しても fail-closed であること ---"
assert_exit2_cmd 'stdin が閉じている' bash -c "exec 0<&-; PATH='$work/bin':\$PATH /bin/sh -c \"\$HOOK_COMMAND\""
assert_exit2_cmd 'stdin がディレクトリ' bash -c "PATH='$work/bin':\$PATH /bin/sh -c \"\$HOOK_COMMAND\" < '$work'"

# シェル変数も read -d '' も NUL を保持できない。payload を変数に載せる実装では
# NUL の手前だけを検査して残りを捨て、良性のコマンドを前に置けば通せた。
assert_exit2_cmd 'payload に NUL が混ざる' bash -c \
  "{ printf '%s' '{\"tool_input\":{\"command\":\"echo ok\"}}'; printf '\\0'; printf 'x'; } | PATH='$work/bin':\$PATH /bin/sh -c \"\$HOOK_COMMAND\""

# 未インストールや PATH の欠落で 127 になると、Claude Code はコマンドを通す。
assert_exit2_cmd 'バイナリが見つからない' bash -c \
  "printf '%s' '{\"tool_input\":{\"command\":\"rm -rf x\"}}' | PATH=/usr/bin:/bin /bin/sh -c \"\$HOOK_COMMAND\""
echo ""

# シグナルは 128+n で終わる。Claude Code はそれをブロックと見なさない。
# 書き手が止まっている間に来たシグナルで固まらないことも同時に見る。
#
# set -m が要る。ジョブ制御なしの非対話シェルは非同期の子の SIGINT を無視に
# 設定し、無視を継承したシグナルはトラップを張れない。Claude Code はフックを
# 前景の子として起動するので、ジョブ制御ありの方が実際の形に近い。
echo "--- シグナルを受けても fail-closed であること ---"
set -m
for sig in TERM HUP INT PIPE; do
  # A signal inherited as ignored stays ignored for a Go program too, so
  # `kill -PIPE` then does nothing. That direction stays fail-closed by another
  # route (a write returns EPIPE and the guard still exits 2), but it is not
  # this assertion, so say so rather than assert it falsely.
  if [[ $(trap -p "SIG$sig") == "trap -- '' SIG$sig" ]]; then
    printf '  SKIP SIG%s: 親が無視に設定しており、ハンドラを張れない\n' "$sig"
    continue
  fi
  fifo="$work/fifo-$sig"
  mkfifo "$fifo"
  # sh がフックを exec していなければ、シグナルは sh が受けて 128+n で終わる。
  # settings.json のコマンドそのものへ送って、その形も含めて見る。
  PATH="$work/bin:$PATH" /bin/sh -c "$HOOK_COMMAND" <"$fifo" >/dev/null 2>&1 &
  hook_pid=$!
  exec 9>"$fifo"
  sleep 0.3
  kill "-$sig" "$hook_pid" 2>/dev/null || true
  # macOS の Go ランタイムは書き込み以外から来た SIGPIPE を Notify に渡さず捨てる。
  # 捨てられても止まらずに判定まで進むことを、続けて payload を送って見る。Linux では
  # Notify に渡るので送らず、入力が止まったままでもシグナルで終わることを見る。
  if [[ $sig == PIPE && $(uname) == Darwin ]]; then
    printf '%s' '{"tool_input":{"command":"git fetch --depth 1"}}' >&9
    exec 9>&-
  fi
  (
    sleep 5
    kill -KILL "$hook_pid" 2>/dev/null
  ) &
  watchdog=$!
  sig_rc=0
  wait "$hook_pid" 2>/dev/null || sig_rc=$?
  kill "$watchdog" 2>/dev/null || true
  wait "$watchdog" 2>/dev/null || true
  exec 9>&-
  if [ "$sig_rc" -eq 2 ]; then
    pass "blocked: SIG$sig を受けた"
  else
    fail "blocked: SIG$sig を受けた: exit $sig_rc, want 2"
  fi
done
set +m
echo ""

# ブロックの出力に失敗しても終了コードは変わらず、確認の出力に失敗したらブロックに倒す。ここで見るのは
# 「書き込みが失敗しても exit 2 のままで、141 などに化けないこと」である。
#
# fd を最初から閉じる (>&- 2>&-) のと、読み手が先に消えるのは別物である。前者の
# 書き込みエラーは EBADF、後者は EPIPE か SIGPIPE になる。両方を見る。
echo "--- 出力の書き込みが失敗しても判定が覆らないこと ---"
# macOS には /dev/full が無い。
if [[ -e /dev/full ]]; then
  assert_exit2_cmd '確認の JSON を書けない (ENOSPC)' bash -c \
    "printf '%s' '{\"tool_input\":{\"command\":\"gh api -X POST r\"}}' | '$GUARD' banned >/dev/full"
fi
blocked_payload='{"tool_input":{"command":"git fetch --depth 1"}}'

assert_exit2_cmd '出力 fd が最初から閉じている (EBADF)' bash -c \
  "printf '%s' '$blocked_payload' | '$GUARD' banned >&- 2>&-"

# head が即座に抜けて読み口が閉じるので、フックの書き込みは EPIPE になる。
# PIPESTATUS で見るのはフック自身の終了コードで、head のものではない。
broken_pipe_run="printf '%s' '$blocked_payload' | { '$GUARD' banned 2>&1; } | head -c 0; exit \${PIPESTATUS[1]}"

assert_exit2_cmd '読み手が先に消える (EPIPE/SIGPIPE)' bash -c "$broken_pipe_run"
assert_exit2_cmd 'SIGPIPE 無視の親 + 読み手が先に消える' bash -c "trap '' PIPE; $broken_pipe_run"

allow_output=$(printf '%s' '{"tool_input":{"command":"echo hi"}}' | hook 2>&1)
if [ -z "$allow_output" ]; then
  pass "allowed: 通過時は 1 バイトも書かない"
else
  fail "通過時に出力があった: ${allow_output%%$'\n'*}"
fi
echo ""

finish banned-commands

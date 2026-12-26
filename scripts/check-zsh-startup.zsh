#!/usr/bin/env zsh
# Usage: [ZST_CASES='enter tab ...'] zsh scripts/check-zsh-startup.zsh [--baseline <rev>]
#
# 起動直後の入力処理 (.zshrc の zsh-startup キーマップと zsh-defer のパッチ) を擬似端末で試験する。
# 作業ツリーから Home Manager の世代をビルドして一時 ZDOTDIR で zsh -i を起動するため、
# home-manager switch の前に試せる。実際の zeno、mise、Starship を使い、結果がタイミングに
# 左右されるので CI では動かさない。--baseline を渡すと、その rev の世代と交互に計測して比べる。
# ZST_CASES を渡すとそのケースだけを実行する (性能計測は常に行う)。
# 残った zeno サーバを /proc の環境変数から探して止めるため Linux 専用。
emulate -R zsh
setopt pipe_fail extended_glob
zmodload zsh/zpty zsh/datetime zsh/zselect

REPO=${0:A:h:h}
baseline=
if [[ ${1-} == --baseline ]]; then
  baseline=${2:?usage: zsh $0 [--baseline <rev>]}
fi

T=$(mktemp -d) || exit 1
W=$T/work
mkdir -p $W $T/zeno
print '[env]\nZST_MISE = "ok"' >$W/mise.toml

kill_strays() {
  local p e
  for p in /proc/<->(N); do
    [[ ${p:t} == $$ ]] && continue
    e=$(<$p/environ) 2>/dev/null || continue
    [[ $e == *ZDOTDIR=$T/* ]] && kill ${p:t} 2>/dev/null
  done
}
cleanup() {
  zpty -d 2>/dev/null
  kill_strays
  rm -rf -- $T
}
trap cleanup EXIT
trap 'exit 130' INT TERM

cat >$T/probes.zsh <<'EOF'
zmodload zsh/datetime
_zst_log() { print -r -- "$EPOCHREALTIME $*" >>| $ZST_LOG }
functions[_zsh-defer-apply]='_zst_log apply-start "$1"; {'$functions[_zsh-defer-apply]'} always { _zst_log apply-end }'
(( ! $+functions[_zsh-startup-flush] )) ||
  functions[_zsh-startup-flush]='_zst_log flush-start; '$functions[_zsh-startup-flush]
functions[starship_zle-keymap-select]='_zst_log keymap "$1" "$KEYMAP"; '$functions[starship_zle-keymap-select]
functions[zle]='[[ ${1-} != reset-prompt ]] || _zst_log reset-prompt; builtin zle "$@"'
_zst_widget() { _zst_log widget $LASTWIDGET }
add-zle-hook-widget zle-line-pre-redraw _zst_widget
_zst_line_init() { _zst_log line-init }
add-zle-hook-widget zle-line-init _zst_line_init
_zst_viins() { zle -K viins }
zle -N _zst_viins
bindkey '^X^K' _zst_viins
zst_report() { print -r -- "$1:${#_zsh_defer_tasks}:${+functions[_zsh_highlight]}:${ZST_MISE-unset}" }
for _zst_f in enter ctrlj xyz xm sp tab hist; do functions[zst_$_zst_f]="zst_report ${(U)_zst_f}"; done
zst_あい() { zst_report JP }
zst_never() { print -r -- NEVER-RAN }
[[ -z ${ZST_INJECT_FAIL-} ]] || _zsh_defer_tasks=("0 12c return 42" "0 12 source /nonexistent/zst" $_zsh_defer_tasks)
# .zshrc の最後のタスクの後に並ぶ目印。-a は余分なフックと再描画を起こさないため
zsh-defer -a -c ":"
EOF

build_zdot() { # <flake ref> <dir>
  local gen src f
  gen=$(nix build --no-link --print-out-paths "$1#homeConfigurations.wsl.activationPackage") || return
  src=$gen/home-files/.config/zsh
  mkdir -p $2
  for f in $src/*(DN); do
    [[ ${f:t} == .zsh(rc|env) ]] || ln -s ${f:A} $2/${f:t}
  done
  # 世代の .zshenv が ZDOTDIR と evalcache の場所を普段のものに戻すため、一時ディレクトリを指し直す
  print -r -- "_zst_dir=\$ZDOTDIR; source ${(q)src}/.zshenv; ZDOTDIR=\$_zst_dir ZSH_EVALCACHE_DIR=\$_zst_dir/evalcache" >$2/.zshenv
  print -r -- "source ${(q)src}/.zshrc; source ${(q)T}/probes.zsh" >$2/.zshrc
}

# 親シェルの zeno のソケットや mise の状態を引き継ぐと、試験用シェルが親の zeno サーバを止めてしまう。
# 試験のコマンドが実際の zeno の履歴 DB に残らないよう、ZENO_HISTORY_SUPPRESS で記録を止める
envargs=(env)
for v in ${(k)parameters[(R)*export*]}; do
  [[ $v == (ZENO_*|__MISE_*|STARSHIP_SESSION_KEY|HERDR_*|WEZTERM_PANE|TMUX|TMUX_PANE|ZDOTDIR|HISTFILE) ]] && envargs+=(-u $v)
done

ZST_OUT= ZST_FD= ZST_LOG=
start_shell() { # <zdotdir> <name> [VAR=value...]
  ZST_LOG=$T/$2.log
  : >|$ZST_LOG
  # .zshrc は HISTFILE を $ZDOTDIR/.zsh_history に固定するため、そこに履歴を置く
  print -r -- ': 0:0;zst_hist' >|$1/.zsh_history
  ZST_OUT=
  zpty -b zst "stty rows 40 columns 120 && cd ${(q)W} && exec ${(j: :)${(@q)envargs}} TERM=xterm-256color ZDOTDIR=${(q)1} \
ZST_LOG=${(q)ZST_LOG} ZENO_SOCK_DIR=${(q)T}/zeno ZENO_HISTORY_SUPPRESS=1 MISE_TRUSTED_CONFIG_PATHS=${(q)W} \
${(j: :)${(@q)@[3,-1]}} zsh -i"
  ZST_FD=$REPLY
}
# fzf (--height) はカーソル位置の問い合わせに端末が答えるまで描画しないため、端末の代わりに答える
pump() {
  local c
  while zpty -r -t zst c; do
    ZST_OUT+=$c
    while [[ $c == *$'\e[6n'* ]]; do
      c=${c#*$'\e[6n'}
      zpty -w -n zst $'\e[1;1R'
    done
  done
}
stop_shell() {
  local -F end=$((EPOCHREALTIME + 3))
  zpty -w -n zst $'\C-uexit\r' 2>/dev/null
  while zpty -t zst 2>/dev/null && (( EPOCHREALTIME < end )); do
    pump
    zselect -t 1 -r $ZST_FD
  done
  zpty -d zst
  kill_strays
}
send() { zpty -w -n zst "$1" }
# 待つ秒数の上限。負荷が高いと、キャッシュを一から作る起動だけで 10 秒近くかかる
typeset -i LIMIT=30
# 出力の offset 文字目以降に literal が現れるまで待つ。タイムアウトは失敗
wait_out() { # <literal> [offset]
  local -F end=$((EPOCHREALTIME + LIMIT))
  while (( EPOCHREALTIME < end )); do
    pump
    [[ ${ZST_OUT[${2:-1},-1]} == *"$1"* ]] && return 0
    zselect -t 1 -r $ZST_FD
  done
  return 1
}
wait_log() { # <literal>
  local -F end=$((EPOCHREALTIME + LIMIT))
  while (( EPOCHREALTIME < end )); do
    pump
    [[ $(<$ZST_LOG) == *"$1"* ]] && return 0
    zselect -t 1
  done
  return 1
}
log_lines() { print -rl -- "${(@)${(f)$(<$ZST_LOG)}#* }" }
# 目印のタスク (probes.zsh の末尾) が始まり、実行中のタスクがなくなるまで待つ
wait_defer_done() {
  local -F end=$((EPOCHREALTIME + LIMIT))
  local l
  while (( EPOCHREALTIME < end )); do
    pump
    l=$(<$ZST_LOG)
    [[ $l == *'apply-start c :'* ]] &&
      (( ${(M)#${(f)l}:#* apply-start *} == ${(M)#${(f)l}:#* apply-end} )) && return 0
    zselect -t 1
  done
  reason='deferred tasks did not finish'
  return 1
}
wait_log_grows() { # <line count>
  local -F end=$((EPOCHREALTIME + LIMIT))
  while (( EPOCHREALTIME < end )); do
    pump
    (( ${#${(f)"$(<$ZST_LOG)"}} > $1 )) && return 0
    zselect -t 1
  done
  reason='nothing happened'
  return 1
}
# 次の行の編集が始まるまで待つ
wait_prompt() {
  local -i n=${(M)#${(f)"$(<$ZST_LOG)"}:#* line-init}
  local -F end=$((EPOCHREALTIME + LIMIT))
  while (( EPOCHREALTIME < end )); do
    pump
    (( ${(M)#${(f)"$(<$ZST_LOG)"}:#* line-init} > n )) && return 0
    zselect -t 1
  done
  reason='no new prompt'
  return 1
}

typeset -i failures=0
reason=
pass() { print -r -- "ok    $1" }
fail() { print -r -- "FAIL  $1: $2"; failures+=1 }
expect_out() { wait_out "$1" || { reason="no output '$1'"; return 1 } }
expect_log() { wait_log "$1" || { reason="no log '$1'"; return 1 } }
gated() { [[ $(<$ZST_LOG) == *flush-start* ]] || { reason='key was not gated'; return 1 } }

# 各ケースは最初のプロンプトが出た直後、遅延タスクの実行中にキーを送る
case_enter() { send zst_enter$'\r' && expect_out ENTER:0:1:ok && gated }
case_ctrlj() { send zst_ctrlj$'\n' && expect_out CTRLJ:0:1:ok && gated }
case_left() { send zst_xz$'\eODy\r' && expect_out XYZ:0:1:ok }
case_up() { send zst_h$'\eOA\r' && expect_out HIST:0:1:ok }
case_japanese() { send zst_あいう$'\x7f\r' && expect_out JP:0:1:ok }
case_paste() { send $'\e[200~zst_あい\e[201~\r' && expect_out JP:0:1:ok }
case_space() { send 'zst_sp ' && expect_log 'widget zeno-auto-snippet' && send $'\r' && expect_out SP:0:1:ok }
case_tab() { send zst_ta$'\t' && expect_log 'widget zeno-completion' && send $'\r' && expect_out TAB:0:1:ok }
# zeno の履歴は HISTFILE ではなく実際の履歴 DB から読むため、fzf が開いたら選ばずに閉じる
case_ctrlr() {
  local -i off=$((${#ZST_OUT} + 1))
  send $'\C-r' && wait_out '╭' $off && send $'\C-g' && expect_log 'widget zeno-smart-history-selection'
}
case_ctrlx_space() { send $'zst_sp\C-x ' && expect_log 'widget zeno-insert-space' && send $'\r' && expect_out SP:0:1:ok }
case_ctrlx_enter() { send $'zst_xm\C-x\C-m' && expect_out XM:0:1:ok }
# 端末は Ctrl+C で未読の入力を捨てるため、zzz が表示されてから送る。遅延タスクの実行中なら
# Ctrl+C はタスクだけを中断して行は残るので、ログが進むのを待ってから Ctrl+U で行を消す。
# Ctrl+C の直後の1文字は zle に届かないため、先頭に空白を置いて吸収する
case_ctrlc() {
  local -i off=$((${#ZST_OUT} + 1)) n
  send zzz && wait_out zzz $off || return
  n=${#${(f)"$(<$ZST_LOG)"}}
  send $'\C-c'
  wait_log_grows $n && send $' \C-uzst_enter\r' && expect_out ENTER:0:1:ok
}
case_ctrlc_flush() {
  send zst_never$'\r' && expect_log flush-start && send $'\C-c' && wait_prompt &&
    send $' zst_enter\r' && expect_out ENTER:0:1:ok || return
  [[ $ZST_OUT != *NEVER-RAN* ]] || { reason='interrupted command ran'; return 1 }
}
# キャッシュを作ったシェルの PATH と環境変数が、次に開くシェルに移らないことを確かめる。
# zcalc は zsh 付属の関数で、carapace が登録するのは CARAPACE_BRIDGES が効いたときだけである
case_cached_env() {
  wait_defer_done || return
  stop_shell
  [[ -n $T/zdot/evalcache/init-*(#qN) ]] || { reason='no cache was made'; return 1 }
  start_shell $T/zdot cached_env
  wait_defer_done && send $'print -r -- CACHED:${path[(r)/zst_marker]:-clean}:$_comps[zcalc]:\r' && expect_out CACHED:clean:_zcalc:
}
# 標準の fpath だけで作った一覧が $ZDOTDIR/.zcompdump にあっても、プラグインの補完が残ることを確かめる
case_completion_dump() {
  wait_defer_done || return
  stop_shell
  ZDOTDIR=$T/zdot zsh --no-rcs -c 'autoload -Uz compinit && compinit -u' || return
  start_shell $T/zdot completion_dump
  wait_defer_done && send $'print -r -- COMP:$_comps[bundle]:\r' && expect_out COMP:_bundle:
}
case_task_failure() { case_enter }
case_idle_redraw() {
  wait_defer_done || return
  local -a lines=("${(@f)$(log_lines)}")
  local i
  for i in {1..$#lines}; do
    [[ $lines[i] == 'keymap '*zsh-startup* && ${lines[i+1]-} == reset-prompt ]] &&
      { reason="redraw on '$lines[i]'"; return 1 }
  done
  [[ ${(F)lines} == *'keymap zsh-startup main'* ]] || { reason='did not return to main'; return 1 }
  send $'\C-x\C-k' && expect_log 'keymap main viins' || return
  [[ $(log_lines) == *$'keymap main viins\nreset-prompt'* ]] || { reason='no redraw on main -> viins'; return 1 }
}

run_cases() { # <zdotdir>
  local c env
  for c in ${=ZST_CASES:-cached_env completion_dump enter ctrlj left up japanese paste space tab ctrlr ctrlx_space ctrlx_enter ctrlc ctrlc_flush task_failure idle_redraw}; do
    env=()
    [[ $c == task_failure ]] && env=(ZST_INJECT_FAIL=1)
    # mise が PATH の値を出力する条件 (有効化済みを示す __MISE_DIFF と、shims を含む PATH) をそろえる
    [[ $c == cached_env ]] && env=(PATH=/zst_marker:$HOME/.local/share/mise/shims:$PATH __MISE_DIFF= CARAPACE_BRIDGES=zsh) && rm -rf -- $1/evalcache
    reason=
    start_shell $1 $c $env
    if wait_out $'\e[?2004h' && case_$c; then
      pass $c
    else
      fail $c ${reason:-timeout}
      print -r -- "      output: ${(q+)ZST_OUT[-400,-1]}"
    fi
    stop_shell
  done
}

typeset -F t0 sent
typeset -i r_prompt r_echo r_done
# 最初の遅延タスクの実行中に1文字送り、表示されるまでを測る。その条件を満たさない試行は無効
measure_once() { # <zdotdir>
  local -a lines
  local l t s=0 e=0 d=0
  t0=$EPOCHREALTIME
  start_shell $1 perf
  wait_out $'\e[?2004h' || { stop_shell; return 1 }
  r_prompt=$(( (EPOCHREALTIME - t0) * 1000 ))
  wait_log apply-start || { stop_shell; return 1 }
  local -i off=$((${#ZST_OUT} + 1))
  sent=$EPOCHREALTIME
  send Q
  wait_out Q $off || { stop_shell; return 1 }
  r_echo=$(( (EPOCHREALTIME - sent) * 1000 ))
  wait_defer_done || { stop_shell; return 1 }
  stop_shell
  lines=("${(@f)$(<$ZST_LOG)}")
  for l in $lines; do
    t=${l%% *}
    (( s == 0 )) && [[ $l == *' apply-start '* ]] && s=$t
    (( e == 0 )) && [[ $l == *' apply-end' ]] && e=$t
    [[ $l == *' apply-start c :' ]] && d=-1
    (( d < 0 )) && [[ $l == *' apply-end' ]] && d=$t
  done
  (( s < sent && sent < e && d > 0 )) || return 1
  r_done=$(( (d - t0) * 1000 ))
}
median() {
  local -a v=(${(on)@})
  local -i h=$(( ($#v + 1) / 2 ))
  printf '%g\n' $(( ($#v % 2) ? v[h] : (v[h] + v[h + 1]) / 2.0 ))
}

print -r -- "building $REPO"
build_zdot $REPO $T/zdot || exit 1
if [[ -n $baseline ]]; then
  print -r -- "building $baseline"
  build_zdot "git+file://$REPO?rev=$(git -C $REPO rev-parse $baseline)" $T/base || exit 1
fi

run_cases $T/zdot

variants=(zdot ${baseline:+base})
typeset -A P E D
typeset -i tries=0 valid=0
# 初回はキャッシュが冷えているため捨て、有効な6回の中央値を取る
while (( valid < 7 && tries < 20 )); do
  tries+=1
  typeset -A row=()
  for v in $variants; do
    measure_once $T/$v || continue 2
    row[$v]="$r_prompt $r_echo $r_done"
  done
  for v in $variants; do
    m=(${=row[$v]})
    P[$v]+=" $m[1]" E[$v]+=" $m[2]" D[$v]+=" $m[3]"
  done
  valid+=1
done
if (( valid < 7 )); then
  fail perf "only $valid valid trials in $tries"
else
  typeset -A mp me md
  for v in $variants; do
    mp[$v]=$(median ${${=P[$v]}[2,-1]}) me[$v]=$(median ${${=E[$v]}[2,-1]}) md[$v]=$(median ${${=D[$v]}[2,-1]})
    print -r -- "perf  $v: first-prompt=$mp[$v]ms input-echo=$me[$v]ms defer-done=$md[$v]ms (input-echo trials:$E[$v])"
  done
  (( me[zdot] <= 80 )) && pass 'perf input-echo <= 80ms' || fail perf "input-echo $me[zdot]ms > 80ms"
  if [[ -n $baseline ]]; then
    (( mp[zdot] <= mp[base] + 5 )) && pass 'perf first-prompt <= baseline + 5ms' ||
      fail perf "first-prompt $mp[zdot]ms > baseline $mp[base]ms + 5ms"
    (( md[zdot] * 100 <= md[base] * 115 )) && pass 'perf defer-done <= baseline + 15%' ||
      fail perf "defer-done $md[zdot]ms > baseline $md[base]ms + 15%"
  fi
fi

(( failures == 0 ))

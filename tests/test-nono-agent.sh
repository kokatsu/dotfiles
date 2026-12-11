#!/usr/bin/env bash
set -eEuo pipefail
trap 'printf "line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

# bwrap を使う経路だけを検証する
if [[ $(uname) != Linux ]]; then
  echo "nono-agent: skipped (Linux only)"
  exit 0
fi

repo_root=$(git rev-parse --show-toplevel)
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
# /tmp からの起動は拒否されるため、/tmp だけを除いた写しを使う
# nono.nix と同じく共有の処理を前に連結する
cat "$repo_root/scripts/agent-resume.sh" "$repo_root/scripts/nono-agent.sh" | sed 's#^/tmp/\* | ##' >"$test_dir/nono-agent.sh"
mkdir -p "$test_dir/bin" "$test_dir/home" "$test_dir/repo"
export TEST_DIR="$test_dir" HOME="$test_dir/home"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE HERDR_PANE_ID

cat >"$test_dir/bin/systemd-run" <<'EOF'
#!/usr/bin/env bash
while [[ $1 != -- ]]; do shift; done
shift
exec "$@"
EOF
cat >"$test_dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >>"$TEST_DIR/calls"
case $2 in
is-active) exit "${ACTIVE_STATUS:-0}" ;;
stop) exit "${STOP_STATUS:-0}" ;;
esac
exit "${SYSTEMCTL_STATUS:-0}"
EOF
cat >"$test_dir/bin/bwrap" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$TEST_DIR/args"
[[ $(<.git/commondir) == ./ ]] || exit 90
eval "${DURING:-}"
exit "${BWRAP_STATUS:-0}"
EOF
cat >"$test_dir/bin/herdr" <<'EOF'
#!/usr/bin/env bash
echo "herdr $*" >>"$TEST_DIR/calls"
EOF
chmod +x "$test_dir"/bin/*
export PATH="$test_dir/bin:$PATH"
export NONO_AGENT_CLAUDE=/claude NONO_AGENT_CODEX=/codex NONO_AGENT_PI=/pi NONO_AGENT_WATCH=/watch
export NONO_AGENT_DOTFILES="$repo_root" NONO_AGENT_LIVE_PATHS="live/dir"

run() {
  local want=$1 got=0
  shift
  : >"$test_dir/calls"
  : >"$test_dir/args"
  bash -euo pipefail "$test_dir/nono-agent.sh" "$@" >"$test_dir/out" 2>"$test_dir/err" </dev/null || got=$?
  if ((got != want)); then
    printf 'nono-agent %s: exit %s, want %s\n' "$*" "$got" "$want" >&2
    cat "$test_dir/err" >&2
    exit 1
  fi
}
# 端末に出すときだけ再開コマンドを出すので、pty の中で動かす。
# script は $SHELL で起動するので、PATH を設定し直さない bash にする
run_tty() {
  : >"$test_dir/args"
  SHELL=$(command -v bash) script -qec "$(printf '%q ' bash -euo pipefail "$test_dir/nono-agent.sh" "$@")" /dev/null </dev/null |
    tr -d '\r' >"$test_dir/out"
}
has_arg() { grep -Fxq -- "$1" "$test_dir/args"; }
lacks_arg() { ! has_arg "$1"; }
read_only() { grep -Fx -A2 -- --ro-bind "$test_dir/args" | grep -Fxq -- "$PWD/$1"; }

# 起動を拒否する場所と引数
cd "$test_dir/home"
run 1 claude
cd "$test_dir/repo"
run 1 claude
git init -q .
run 2 unknown

# 保護、終了コード、後始末
echo 'amends "./hk.pkl"' >hk.local.pkl
BWRAP_STATUS=7 run 7 claude
for path in .git/hooks .git/config .git/commondir .git/modules .claude .codex .pi hk.local.pkl; do
  read_only "$path"
done
lacks_arg "$PWD/live/dir"
[[ ! -e .git/commondir && ! -e .claude && ! -e .codex && ! -e .pi ]]

# 空でない .claude は消さない
mkdir .claude && echo '{}' >.claude/settings.json
run 0 claude
[[ -e .claude/settings.json ]]

# もともとあった空の .claude は残し、作ったものだけ消す
git init -q ../empty && cd ../empty
mkdir .claude
run 0 claude
[[ -d .claude && ! -e .codex && ! -e .pi ]]

# 最初のセッションを先に閉じても、最後のセッションが作成記録を引き継ぐ
wait_for_file() {
  for ((attempt = 0; attempt < 200; attempt++)); do
    [[ ! -f $1 ]] || return 0
    sleep 0.01
  done
  return 1
}
export -f wait_for_file
DURING='touch "$TEST_DIR/first-ready"; wait_for_file "$TEST_DIR/first-exit"' \
  bash -euo pipefail "$test_dir/nono-agent.sh" claude &
first=$!
wait_for_file "$test_dir/first-ready"
DURING='touch "$TEST_DIR/second-ready"; wait_for_file "$TEST_DIR/second-exit"' \
  bash -euo pipefail "$test_dir/nono-agent.sh" pi &
second=$!
wait_for_file "$test_dir/second-ready"
touch "$test_dir/first-exit"
wait "$first"
[[ -d .codex && -d .pi ]]
touch "$test_dir/second-exit"
wait "$second"
[[ -d .claude && ! -e .codex && ! -e .pi ]]

# git の参照先を別に持つリポジトリの commondir には触れない
echo ../shared >.git/commondir
run 1 claude
[[ $(<.git/commondir) == ../shared ]]
rm .git/commondir

# 異常終了で残った自分の commondir は引き継いで消す
echo ./ >.git/commondir
run 0 claude
[[ ! -e .git/commondir ]]

# core.hooksPath の先は未作成でも守る。macOS では守れないので拒否する
git config core.hooksPath .husky/_
run 0 claude
read_only .husky/_
printf '#!/bin/sh\necho Darwin\n' >"$test_dir/bin/uname"
chmod +x "$test_dir/bin/uname"
run 1 claude
rm "$test_dir/bin/uname"

# ルート自身がフックの置き場所なら守れない
for hooks_path in . ./ "$PWD"; do
  git config core.hooksPath "$hooks_path"
  run 1 claude
done
cd ../repo

# dotfiles では直接参照されている場所も守り、親もマウントポイントにする
mkdir -p live/dir
NONO_AGENT_DOTFILES=$PWD run 0 claude
read_only live/dir
has_arg "$PWD/live"

# 通常ファイルの .pi も壊さずに守る
echo x >.pi
run 0 claude
read_only .pi
[[ $(<.pi) == x ]]
rm .pi

# symlink は守れないので拒否する
mv .claude real && ln -s real .claude
run 1 claude
rm .claude && mv real .claude

# セッション中に現れたものを知らせる
DURING='touch hk.pkl; mkdir -p .config sub/.git; touch .config/hk.pkl' run 0 claude
grep -Fxq hk.pkl "$test_dir/err"
grep -Fxq .config/hk.pkl "$test_dir/err"
grep -Fxq sub/.git "$test_dir/err"
run 0 claude
[[ ! -s $test_dir/err ]]

# 保護が外れたら scope を強制終了する
DURING='echo /lost >&8' run 0 claude
grep -q '^systemctl --user kill --signal=KILL nono-agent-.*\.scope$' "$test_dir/calls"
grep -Fq /lost "$test_dir/err"

# 監視が黙ったまま正常に終わったら警告せず、残ったプロセスを scope ごと止める
run 0 claude
[[ ! -s $test_dir/err ]]
grep -q '^systemctl --user stop nono-agent-.*\.scope$' "$test_dir/calls"
if grep -q 'kill' "$test_dir/calls"; then exit 1; fi

# 監視の ok が途切れたら scope を強制終了する。外側は done を書いて終了コードを返すところまで進む
NONO_AGENT_WATCH_TIMEOUT=1 DURING='echo ok >&8; sleep 2.5' BWRAP_STATUS=7 run 7 claude
grep -q '^systemctl --user kill --signal=KILL nono-agent-.*\.scope$' "$test_dir/calls"
grep -q '^systemctl --user stop nono-agent-.*\.scope$' "$test_dir/calls"
grep -Fq '1秒間応答がなかったため' "$test_dir/err"

# scope を止められなかったらそれを知らせる。止まった監視が fd 8 を持ち続けても、done で読み手は終わる
started=$SECONDS
# shellcheck disable=SC2016
SYSTEMCTL_STATUS=1 NONO_AGENT_WATCH_TIMEOUT=1 DURING='sleep 20 & echo $! >"$TEST_DIR/holder"; sleep 2.5' run 0 claude
kill "$(<"$test_dir/holder")"
((SECONDS - started < 10))
grep -Fq '止められませんでした' "$test_dir/err"

# 終了後に残った scope を止められなかったら知らせる。scope が既に無ければ何もしない
STOP_STATUS=1 run 0 claude
grep -q 'nono-agent-.*\.scope を手動で止めてください' "$test_dir/err"
ACTIVE_STATUS=3 run 0 claude
[[ ! -s $test_dir/err ]]
if grep -q ' stop ' "$test_dir/calls"; then exit 1; fi

# Codex は対話のときだけ --no-daemon を付ける
run 0 codex
has_arg --no-daemon
run 0 codex review
lacks_arg --no-daemon

# Pi は専用の設定ディレクトリで起動する
run 0 pi
has_arg /pi
has_arg nono-agent-pi
has_arg "PI_CODING_AGENT_DIR=$(realpath -- "$HOME")/.local/share/nono-agent/pi"
has_arg "FFF_FRECENCY_DB=$HOME/.local/share/nono-agent/pi/fff/frecency"
has_arg "FFF_HISTORY_DB=$HOME/.local/share/nono-agent/pi/fff/history"
run 0 codex
lacks_arg "FFF_FRECENCY_DB=$HOME/.local/share/nono-agent/pi/fff/frecency"
lacks_arg "FFF_HISTORY_DB=$HOME/.local/share/nono-agent/pi/fff/history"

# Herdr の socket や環境変数は渡さず、表示だけを外側で更新する
HERDR_PANE_ID=p1 HERDR_SOCKET_PATH=/sock run 0 claude
has_arg HERDR_SOCKET_PATH
grep -q 'report-metadata p1 --source nono --display-agent' "$test_dir/calls"
grep -q 'report-metadata p1 --source nono --clear-display-agent' "$test_dir/calls"

# 終了後に、記録されたセッションを nono-agent で再開するコマンドを出す
cat >"$test_dir/claude.jsonl" <<'EOF'
{"type":"api-request","querySource":"repl_main_thread","params":{"model":"claude-a","output_config":{"effort":"low"}}}
{"type":"api-request","querySource":"agent","params":{"model":"claude-sub"}}
{"type":"api-request","querySource":"repl_main_thread","params":{"model":"claude-b[1m]","output_config":{"effort":"high"}}}
EOF
mv "$test_dir/claude.jsonl" "$test_dir/11111111-2222-3333-4444-555555555555.jsonl"
cat >"$test_dir/codex-main.jsonl" <<'EOF'
{"type":"session_meta","payload":{"id":"main-id","source":"cli"}}
{"type":"turn_context","payload":{"model":"gpt-a","effort":"low"}}
{"type":"turn_context","payload":{"model":"gpt-b","effort":"xhigh"}}
EOF
cat >"$test_dir/codex-sub.jsonl" <<'EOF'
{"type":"session_meta","payload":{"id":"sub-id","source":{"subagent":"review"}}}
{"type":"turn_context","payload":{"model":"gpt-sub","effort":"low"}}
EOF
# shellcheck disable=SC2016
record='printf "%s\n" "$@" >>"$(sed -nE "s/^DOTFILES_(CLAUDE|CODEX)_SESSION_REF=//p" "$TEST_DIR/args")"'
DURING="set -- $test_dir/11111111-2222-3333-4444-555555555555.jsonl; $record" run_tty --allow /x claude
grep -Fxq -- "--plugin-dir" "$test_dir/args"
# 記録先は自分のエージェントの分だけ渡す
if grep -q '^DOTFILES_CODEX_SESSION_REF=' "$test_dir/args"; then exit 1; fi
grep -Fxq '再開: nono-agent --allow /x claude --resume 11111111-2222-3333-4444-555555555555' "$test_dir/out"
[[ -z $(find "$HOME/.local/share/nono-agent" -name 'session.*') ]]
DURING="set -- $test_dir/codex-main.jsonl $test_dir/codex-sub.jsonl; $record" run_tty codex
grep -Fxq '再開: nono-agent codex resume main-id' "$test_dir/out"
# 対話のセッションが記録されないか、端末に出さないなら何も出さない
run_tty claude
[[ ! -s $test_dir/out ]]
DURING="set -- $test_dir/codex-sub.jsonl; $record" run_tty codex
[[ ! -s $test_dir/out ]]
DURING="set -- $test_dir/codex-main.jsonl; $record" run 0 codex
[[ ! -s $test_dir/out ]]
DURING="set -- $test_dir/11111111-2222-3333-4444-555555555555.jsonl; $record" run_tty claude -p --resume x
[[ ! -s $test_dir/out ]]
DURING="set -- $test_dir/codex-main.jsonl; $record" run_tty codex exec resume x
[[ ! -s $test_dir/out ]]

# 会話の保存先がまだ無くても、再開は CLI に任せる
run 0 codex resume --help
has_arg --help
run 0 claude --resume 11111111-2222-3333-4444-555555555555
lacks_arg --model

# 再開するときは最後の対話リクエストの model と effort を補う。指定があれば補わない
data=$HOME/.local/share/nono-agent
mkdir -p "$data/claude/projects/p" "$data/codex/sessions/2026/12/11"
cp "$test_dir/11111111-2222-3333-4444-555555555555.jsonl" "$data/claude/projects/p/"
cp "$test_dir/codex-main.jsonl" "$data/codex/sessions/2026/12/11/rollout-2026-12-11T00-00-00-main-id.jsonl"
run 0 claude --resume 11111111-2222-3333-4444-555555555555
grep -Fx -A1 -- --model "$test_dir/args" | grep -Fxq 'claude-b[1m]'
has_arg high
run 0 claude -r 11111111-2222-3333-4444-555555555555 --model other
lacks_arg 'claude-b[1m]'
lacks_arg high
run 0 codex resume main-id -- prompt
grep -Fx -A6 -- main-id "$test_dir/args" | tr '\n' ' ' | grep -Fq 'main-id -m gpt-b -c model_reasoning_effort=xhigh -- prompt'
run 0 claude --resume 11111111-2222-3333-4444-555555555555 -- prompt
grep -Fx -A7 -- --resume "$test_dir/args" | tr '\n' ' ' | grep -Fq -- '--model claude-b[1m] --effort high -- prompt'
# `--` より後ろはプロンプトとして扱う
run 0 codex resume main-id -- --model
has_arg model_reasoning_effort=xhigh
run 0 claude --resume 11111111-2222-3333-4444-555555555555 -- -r literal
has_arg high
run 0 claude -- --resume 11111111-2222-3333-4444-555555555555
lacks_arg high
# 対話でない exec の再開や、別の書き方で指定した model には補わない
run 0 codex exec resume main-id prompt
lacks_arg gpt-b
lacks_arg --no-daemon
run 0 codex resume main-id -mother
lacks_arg model_reasoning_effort=xhigh
run 0 codex resume main-id -c 'model="other"'
lacks_arg model_reasoning_effort=xhigh
# ID の前のオプションと、その値は ID として扱わない
run 0 codex -c x=y resume --all -C sub main-id
grep -Fx -A2 -- main-id "$test_dir/args" | tr '\n' ' ' | grep -Fq 'main-id -m gpt-b '
run 0 codex -m resume
lacks_arg model_reasoning_effort=xhigh
run 0 codex resume main-id --config=model=other
lacks_arg model_reasoning_effort=xhigh
run 0 codex resume main-id -cmodel=other
lacks_arg model_reasoning_effort=xhigh
# 接続先を自分で選んでいれば --no-daemon を足さない
run 0 codex --remote ws://x
lacks_arg --no-daemon
run 0 codex --no-daemon
[[ $(grep -cFx -- --no-daemon "$test_dir/args") == 1 ]]
run 0 codex resume missing-id
lacks_arg gpt-b

echo "nono-agent: ok"

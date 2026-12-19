#!/usr/bin/env bash
set -eEuo pipefail
trap 'printf "line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

repo_root=$(git rev-parse --show-toplevel)
scripts="$repo_root/config/terminal/scripts"
rex_scripts="$repo_root/config/rex/scripts"
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
mkdir -p "$test_dir/bin"
export TEST_DIR="$test_dir"
export HERDR_BIN_PATH="$test_dir/bin/herdr"
unset HERDR_ACTIVE_PANE_CWD

# 各ケースが handler.sh に `respond` を定義し、引数全体 ("$*") ごとの応答を返す。
# 呼び出しはすべて calls.jsonl に記録し、notification show は応答なしで成功させる
cat >"$test_dir/bin/herdr" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
jq -cn --args '$ARGS.positional' -- "$@" >>"$TEST_DIR/calls.jsonl"
[[ "$1 $2" == "notification show" ]] && exit 0
# shellcheck source=/dev/null
source "$TEST_DIR/handler.sh"
respond "$*"
EOF
chmod +x "$test_dir/bin/herdr"

start_case() {
  : >"$test_dir/calls.jsonl"
  cat >"$test_dir/handler.sh"
}

# 期待する呼び出しを 1 行 1 コマンドで受け取り、記録と比べる。空白区切りでは表せない
# pane run (先頭に空白を付けて送る) と、notification show は除いて個別に確かめる
expect_calls() {
  local expected actual
  expected=$(jq -cR 'split(" ")')
  actual=$(jq -c 'select(.[0:2] != ["notification", "show"] and .[0:2] != ["pane", "run"])' \
    "$test_dir/calls.jsonl")
  if [[ "$actual" != "$expected" ]]; then
    printf '%s: unexpected calls\n--- expected\n%s\n--- actual\n%s\n' \
      "$1" "$expected" "$actual" >&2
    exit 1
  fi
}

expect_notified() {
  jq -se --arg title "$2" 'any(.[]; .[0:3] == ["notification", "show", $title])' \
    "$test_dir/calls.jsonl" >/dev/null || {
      printf '%s: missing notification %s\n' "$1" "$2" >&2
      exit 1
    }
}

expect_no_notification() {
  if jq -se 'any(.[]; .[0:2] == ["notification", "show"])' "$test_dir/calls.jsonl" >/dev/null; then
    printf '%s: unexpected notification\n' "$1" >&2
    exit 1
  fi
}

# --- pick-agent-path.sh ---

repo="$test_dir/repo"
mkdir -p "$repo/src" "$test_dir/other" "$test_dir/claude/projects/x" "$test_dir/codex/sessions/2026/10/13"
touch "$repo/app.py" "$repo/justfile" "$repo/src/a.ts" "$repo/src/thinking.ts" "$repo/src/tool.ts" \
  "$test_dir/other/app.py"

claude_log="$test_dir/claude/projects/x/s1.jsonl"
jq -cn --arg cwd "$repo" --arg other "$test_dir/other" '
  {type: "assistant", cwd: $cwd, message: {content: [{type: "text", text: "old `app.py` and src/a.ts:12"}]}},
  {type: "user", cwd: $cwd, message: {content: [{type: "text", text: "src/thinking.ts"}]}},
  {type: "assistant", cwd: $cwd, isSidechain: true, message: {content: [{type: "text", text: "src/tool.ts"}]}},
  {type: "assistant", cwd: $cwd, message: {content: [
    {type: "thinking", thinking: "src/thinking.ts"},
    {type: "tool_use", input: {file_path: "src/tool.ts"}},
    {type: "text", text: "見て: `src/a.ts:12`、[app.py:7](\($other)/app.py:7:3)。`justfile` と src と missing.ts"}]}}
' >"$claude_log"
printf '{"type":"assistant","cwd":' >>"$claude_log"

actual=$(bash "$scripts/pick-agent-path.sh" --list claude "$claude_log")
expected=$(printf '%s\t%s\t%s\n' \
  "$test_dir/other/app.py" 7 "${test_dir/#"$HOME"/"~"}/other/app.py:7" \
  "$repo/src/a.ts" 12 "src/a.ts:12" \
  "$repo/justfile" "" "justfile" \
  "$repo/app.py" "" "app.py")
if [[ "$actual" != "$expected" ]]; then
  printf 'pick: claude list\n--- expected\n%s\n--- actual\n%s\n' "$expected" "$actual" >&2
  exit 1
fi

codex_log="$test_dir/codex/sessions/2026/10/13/rollout-2026-10-13T00-00-00-c1.jsonl"
jq -cn --arg cwd "$repo" '
  {type: "session_meta", payload: {id: "c1", cwd: $cwd}},
  {type: "response_item", payload: {type: "message", role: "user", content: [{type: "input_text", text: "app.py"}]}},
  {type: "response_item", payload: {type: "message", role: "assistant", content: [
    {type: "output_text", text: "[a.ts:3](\($cwd)/src/a.ts:3)"}]}}
' >"$codex_log"
actual=$(bash "$scripts/pick-agent-path.sh" --list codex "$codex_log")
expected=$(printf '%s\t%s\t%s' "$repo/src/a.ts" 3 "src/a.ts:3")
if [[ "$actual" != "$expected" ]]; then
  printf 'pick: codex list\n--- expected\n%s\n--- actual\n%s\n' "$expected" "$actual" >&2
  exit 1
fi

# 日本語を含むパスは断片 (src/) にならず、山括弧のリンク先は空白ごと取る。行範囲は先頭の行で開く
touch "$repo/src/日本語.ts" "$repo/src/My File.ts"
jq -cn --arg cwd "$repo" --arg text "\`src/日本語.ts:7\` [a.ts](<$repo/src/a.ts:5>) [My File.ts](<$repo/src/My File.ts:9>) \`app.py:3-4\`" \
  '{type: "assistant", cwd: $cwd, message: {content: [{type: "text", text: $text}]}}' >"$test_dir/jp.jsonl"
actual=$(bash "$scripts/pick-agent-path.sh" --list claude "$test_dir/jp.jsonl")
expected=$(printf '%s\t%s\t%s\n' \
  "$repo/src/a.ts" 5 "src/a.ts:5" \
  "$repo/src/My File.ts" 9 "src/My File.ts:9" \
  "$repo/src/日本語.ts" 7 "src/日本語.ts:7" \
  "$repo/app.py" 3 "app.py:3")
if [[ "$actual" != "$expected" ]]; then
  printf 'pick: non-ASCII and angle links\n--- expected\n%s\n--- actual\n%s\n' "$expected" "$actual" >&2
  exit 1
fi

# 強調の * は前後だけ外し、グロブ (src/*.ts) は src/ の断片にしない
jq -cn --arg cwd "$repo" '{type: "assistant", cwd: $cwd, message: {content: [{type: "text",
  text: "**src/a.ts:7** と *app.py* と **src/日本語.ts**を、src/*.ts"}]}}' >"$test_dir/emphasis.jsonl"
actual=$(bash "$scripts/pick-agent-path.sh" --list claude "$test_dir/emphasis.jsonl")
expected=$(printf '%s\t%s\t%s\n' \
  "$repo/src/a.ts" 7 "src/a.ts:7" \
  "$repo/app.py" "" "app.py" \
  "$repo/src/日本語.ts" "" "src/日本語.ts")
if [[ "$actual" != "$expected" ]]; then
  printf 'pick: emphasis\n--- expected\n%s\n--- actual\n%s\n' "$expected" "$actual" >&2
  exit 1
fi

# fzf は FZF_PICK に一致する最初の行を選び、FZF_KEY=ctrl-o なら Ctrl-o を押したときの出力にする。
# open-in-nvim.sh は HERDR_BIN_PATH を使わず herdr を直接呼ぶので、偽 herdr を PATH の先頭に置く
cat >"$test_dir/bin/fzf" <<'EOF'
#!/usr/bin/env bash
for a; do [[ $a == *'print(ctrl-o)'* && ${FZF_KEY:-} == ctrl-o ]] && echo ctrl-o; done
grep -m"${FZF_COUNT:-1}" -E -- "${FZF_PICK:-}" || true
EOF
cat >"$test_dir/bin/xsel" <<'EOF'
#!/usr/bin/env bash
cat >"$TEST_DIR/clipboard"
EOF
cp "$test_dir/bin/xsel" "$test_dir/bin/pbcopy"
chmod +x "$test_dir/bin/fzf" "$test_dir/bin/xsel" "$test_dir/bin/pbcopy"

run_pick() {
  PATH="$test_dir/bin:$PATH" HERDR_ACTIVE_PANE_ID=p1 \
    CLAUDE_CONFIG_DIR="$test_dir/claude" CODEX_HOME="$test_dir/codex" \
    bash "$scripts/pick-agent-path.sh" "$@"
}

# 閉じる理由は通知ではなく popup に出す。stdin を閉じてキー待ちを抜ける
expect_explained() {
  local out
  out=$(run_pick </dev/null)
  if [[ "$out" != *"$2"* ]]; then
    printf '%s: missing %s\n--- actual\n%s\n' "$1" "$2" "$out" >&2
    exit 1
  fi
  expect_no_notification "$1"
}

start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1") printf '{"result":{"pane":{"agent":null}}}\n' ;;
  *) exit 9 ;;
  esac
}
EOF
expect_explained "pick: no agent" "Claude Code / Codex / Pi のペインではありません"
expect_calls "pick: no agent" <<<"pane get p1"

start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1") printf '{"result":{"pane":{"agent":"claude","agent_session":{"value":"gone"}}}}\n' ;;
  *) exit 9 ;;
  esac
}
EOF
expect_explained "pick: no log" "セッションの会話ログが見つかりません"
expect_calls "pick: no log" <<<"pane get p1"

jq -cn '{type: "assistant", cwd: "/", message: {content: [{type: "text", text: "パスなし"}]}}' \
  >"$test_dir/claude/projects/x/s2.jsonl"
start_case <<'EOF2'
respond() {
  case "$1" in
  "pane get p1") printf '{"result":{"pane":{"agent":"claude","agent_session":{"value":"s2"}}}}\n' ;;
  *) exit 9 ;;
  esac
}
EOF2
expect_explained "pick: no paths" "応答に出たパスも編集したファイルも見つかりません"

# Codex のログは herdr の agent_session ではなく、タイトルと同じ名前のスレッドから探す。
# 名前が同じでも cwd が違うセッション (c3, c5) は候補にしない。最後に調べる c5 が
# 一致しなくても、それまでに見つけた候補で続ける
codex_sessions="$test_dir/codex/sessions/2026/10/13"
for id in c2 c3 c4 c5; do
  cwd=$repo text="\`app.py\`"
  [[ $id == c3 || $id == c5 ]] && cwd=$test_dir/other
  [[ $id == c4 ]] && text="\`justfile\`"
  jq -cn --arg id "$id" --arg cwd "$cwd" --arg text "$text" '
    {type: "session_meta", payload: {id: $id, cwd: $cwd}},
    {type: "response_item", payload: {type: "message", role: "assistant", content: [{type: "output_text", text: $text}]}}
  ' >"$codex_sessions/rollout-2026-10-13T00-00-00-$id.jsonl"
done
jq -cn '
  {id: "c1", thread_name: "old name", updated_at: "2026-10-13T00:00:00Z"},
  {id: "c1", thread_name: "Open target thread", updated_at: "2026-10-13T00:01:00Z"},
  {id: "c2", thread_name: "Dup", updated_at: "2026-10-13T00:02:00Z"},
  {id: "c3", thread_name: "Dup", updated_at: "2026-10-13T00:03:00Z"},
  {id: "c4", thread_name: "Dup", updated_at: "2026-10-13T00:04:00Z"},
  {id: "c5", thread_name: "Dup", updated_at: "2026-10-13T00:05:00Z"}
' >"$test_dir/codex/session_index.jsonl"
codex_pane() {
  jq -cn --arg title "$1" --arg cwd "$TEST_DIR/repo" \
    '{result: {pane: {agent: "codex", agent_session: {value: "stale"}, terminal_title_stripped: $title, cwd: $cwd}}}'
}
export -f codex_pane

start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1") codex_pane "old name" ;;
  *) exit 9 ;;
  esac
}
EOF
expect_explained "pick: codex title from an old name" "タイトルと同じ名前の Codex のセッションが見つかりません"

# 同じ名前が 2 件残れば選ばせる。選んだ c4 のログから justfile をコピーする
start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1") codex_pane "Dup" ;;
  *) exit 9 ;;
  esac
}
EOF
FZF_PICK='^c4[[:space:]]|justfile' run_pick </dev/null
[[ $(<"$test_dir/clipboard") == "$repo/justfile" ]]

pi_log="$test_dir/pi session.jsonl"
jq -cn --arg cwd "$repo" '
  {type: "session", version: 3, cwd: $cwd},
  {type: "message", message: {role: "user", content: [{type: "text", text: "src/tool.ts"}]}},
  {type: "message", message: {role: "assistant", content: [
    {type: "thinking", thinking: "src/thinking.ts"},
    {type: "text", text: "src/a.ts:17"}]}}
' >"$pi_log"
[[ $(bash "$scripts/pick-agent-path.sh" --list pi "$pi_log") == "$(printf '%s\t17\tsrc/a.ts:17' "$repo/src/a.ts")" ]]

start_case <<'EOF'
respond() {
  [[ $1 == "pane get p1" ]] || exit 9
  jq -cn --arg path "$TEST_DIR/pi session.jsonl" '
    {result: {pane: {agent: "pi", agent_session: {agent: "pi", kind: "path", value: $path}}}}'
}
EOF
FZF_PICK='a\.ts' run_pick </dev/null
[[ $(<"$test_dir/clipboard") == "$repo/src/a.ts:17" ]]

# devcontainer のペインでは、ホストとコンテナで共有ワークスペースのパスが違う。
# repo がホスト側、cws がコンテナ側のマウント先で、偽 devcontainer exec の中ではコンテナ側の
# ファイルとして cws を見る。cws の下の overlay は別の場所 (stage) の bind mount、vol は volume で、
# どちらもホストの repo の同名のファイルとは別物になる。link.ts は共有ディレクトリから
# マウントの外 (outside) を指すリンク、h.ts はホスト側だけマウント元の外へ出るリンク。
# cws-other は名前の先頭がマウント先と同じだけのマウント外のディレクトリ。
# volume の元もホストに置き、ホストのパスが実在しても読み替えないことを確かめる。
# read-configuration は Compose の構成と同じく workspaceMount を返さない
real_test_dir=$(realpath "$test_dir")
cws=$real_test_dir/cws
mkdir -p "$cws/src" "$cws/overlay" "$cws/vol" "$cws/dist" "$cws-other" "$repo/overlay" "$repo/vol" "$repo/dist" \
  "$test_dir/stage" "$test_dir/outside" "$test_dir/volume" \
  "$test_dir/container-codex/sessions/2026/10/13"
touch "$cws/src/a.ts" "$cws/overlay/x.ts" "$cws/vol/c.ts" "$cws/h.ts" "$cws-other/b.ts" \
  "$repo/overlay/x.ts" "$repo/vol/c.ts" "$test_dir/stage/x.ts" "$test_dir/outside/l.ts" \
  "$test_dir/volume/c.ts" "$cws/dist/build.js" "$repo/dist/build.js"
ln -s "$real_test_dir/outside/l.ts" "$cws/link.ts"
ln -s "$real_test_dir/outside/l.ts" "$repo/link.ts"
ln -s "$real_test_dir/outside/l.ts" "$repo/h.ts"
cat >"$test_dir/bin/devcontainer" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ $2 == --workspace-folder && $3 == "$TEST_DIR/repo" ]]
if [[ $1 == read-configuration ]]; then
  jq -n --arg ws "$(realpath "$TEST_DIR")/cws" --arg cfg "$TEST_DIR/repo/.devcontainer/devcontainer.json" \
    '{workspace: {workspaceFolder: $ws}, configuration: {configFilePath: {fsPath: $cfg}}}'
  exit
fi
[[ $1 == exec && $4 == --container-id && $5 == dc1 ]]
shift 5
[[ $* == 'env DOTFILES_PICK_REALPATH=1 '*'bash -s -- --codex-'* ||
  $* == 'env DOTFILES_PICK_REALPATH=1 '*'bash -s -- --container-paths '* ]]
# コンテナはホストの環境変数を引き継がない
CODEX_HOME="$TEST_DIR/container-codex" exec env -u PICK_AGENT_EDITS "$@"
EOF
cat >"$test_dir/bin/docker" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
"ps -q --filter label=devcontainer.local_folder=$TEST_DIR/repo --filter label=devcontainer.config_file=$TEST_DIR/repo/.devcontainer/devcontainer.json")
  printf 'dc1\ndc2\n'
  ;;
"inspect dc1")
  case "${PICKER_TEST_MOUNTS:-}" in
  none) printf '[{"Mounts":[]}]\n' && exit ;;
  fail) exit 1 ;;
  esac
  jq -n --arg t "$TEST_DIR" --arg r "$(realpath "$TEST_DIR")" '[{Mounts: [
    {Type: "bind", Source: "\($t)/repo", Destination: "\($r)/cws"},
    {Type: "volume", Source: "\($t)/volume", Destination: "\($r)/cws/vol"},
    {Type: "bind", Source: "\($t)/stage", Destination: "\($r)/cws/overlay"}],
    HostConfig: {Tmpfs: {("\($r)/cws/dist"): ""}}}]'
  ;;
*) exit 9 ;;
esac
EOF
chmod +x "$test_dir/bin/devcontainer" "$test_dir/bin/docker"

container_text="src/a.ts:LINE と overlay/x.ts と vol/c.ts と dist/build.js と link.ts と h.ts と $cws-other/b.ts"
jq -cn --arg cwd "$cws" --arg text "${container_text/LINE/3}" '
  {type: "session_meta", payload: {id: "c1", cwd: $cwd}},
  {type: "response_item", payload: {type: "message", role: "assistant", content: [
    {type: "output_text", text: $text}]}}
' >"$test_dir/container-codex/sessions/2026/10/13/rollout-2026-10-13T00-00-00-c1.jsonl"
cp "$test_dir/codex/session_index.jsonl" "$test_dir/container-codex/"
container_claude_log="$test_dir/container-claude.jsonl"
jq -cn --arg cwd "$cws" --arg text "${container_text/LINE/12}" \
  '{type: "assistant", cwd: $cwd, message: {content: [{type: "text", text: $text}]}}' >"$container_claude_log"
container_pi_log="$test_dir/container-pi.jsonl"
jq -cn --arg cwd "$cws" --arg text "${container_text/LINE/17}" '
  {type: "session", version: 3, cwd: $cwd},
  {type: "message", message: {role: "assistant", content: [{type: "text", text: $text}]}}
' >"$container_pi_log"

token=$(od -An -N16 -tx1 /dev/urandom | tr -d '[:space:]')
container_ref="/tmp/herdr-path-picker-$token"
mkdir -m 700 -- "$container_ref"
trap 'if [[ -d "$test_dir/locked" ]]; then chmod u+x "$test_dir/locked"; fi
  rm -rf -- "$test_dir" "$container_ref"' EXIT
export PICKER_TEST_TOKEN=$token
# dc-agent が報告した PID 4242 が、PICKER_TEST_FOREGROUND (既定 4242) の foreground にいるかで判定する
container_case=$(
  cat <<'EOF'
respond() {
  case "$1" in
  "pane get p1")
    jq -cn --arg agent "$PICKER_TEST_AGENT" --arg token "$PICKER_TEST_TOKEN" --arg cwd "$TEST_DIR/repo" '
      {result: {pane: {agent: $agent, cwd: $cwd, terminal_title_stripped: "Open target thread",
        tokens: {path_picker_session: $token, dc_agent_pid: "4242"}}}}'
    ;;
  "pane process-info --pane p1")
    case "${PICKER_TEST_FOREGROUND:-4242}" in
    fail) return 1 ;;
    invalid) printf '{}\n'; return ;;
    esac
    jq -cn --argjson pid "${PICKER_TEST_FOREGROUND:-4242}" '
      {result: {process_info: {foreground_processes: [{pid: $pid, name: "bash"}]}}}'
    ;;
  *) exit 9 ;;
  esac
}
EOF
)
expect_copied() {
  : >"$test_dir/clipboard"
  FZF_PICK=$2 run_pick </dev/null
  [[ $(<"$test_dir/clipboard") == "$3" ]] || {
    printf 'pick: container %s %s\n--- expected\n%s\n--- actual\n%s\n' \
      "$PICKER_TEST_AGENT" "$1" "$3" "$(<"$test_dir/clipboard")" >&2
    exit 1
  }
}
for agent in claude codex pi; do
  export PICKER_TEST_AGENT=$agent
  case "$agent" in
  claude) line=12 && printf '%s\n' "$container_claude_log" >"$container_ref/session" ;;
  codex) line=3 ;;
  pi) line=17 && printf '%s\n' "$container_pi_log" >"$container_ref/session" ;;
  esac
  start_case <<<"$container_case"
  expect_copied "shared path" 'a\.ts' "$repo/src/a.ts:$line"
  # マウントの対応付けはエージェントによらないので、残りは 1 つで足りる
  [[ $agent == claude ]] || continue
  expect_copied "bind mount over the workspace" 'x\.ts' "$test_dir/stage/x.ts"
  expect_copied "label of a shared path" $'\t'"src/a\\.ts:$line\$" "$repo/src/a.ts:$line"
  expect_copied "label of another bind mount" $'\t'"$test_dir/stage/x\\.ts\$" "$test_dir/stage/x.ts"
  expect_copied "volume" 'c\.ts' "$cws/vol/c.ts"
  expect_copied "link out of the mounts" 'link\.ts' "$real_test_dir/outside/l.ts"
  expect_copied "host link out of the bind source" 'h\.ts' "$cws/h.ts"
  expect_copied "path outside the mounts" 'b\.ts' "$cws-other/b.ts"
done
HOME=$test_dir/sta expect_copied "label beside a HOME prefix" $'\t'"$test_dir/stage/x\\.ts\$" "$test_dir/stage/x.ts"
: >"$test_dir/calls.jsonl"
FZF_KEY=ctrl-o FZF_PICK='c\.ts' expect_explained "pick: container volume" "ホストから開けないコンテナ内のパスです"
expect_copied "tmpfs over the workspace" 'dist/build\.js' "$cws/dist/build.js"
: >"$test_dir/calls.jsonl"
FZF_KEY=ctrl-o FZF_PICK='dist/build\.js' expect_explained "pick: container tmpfs" "ホストから開けないコンテナ内のパスです"

export PICKER_TEST_AGENT=claude
printf '%s\n' "$container_claude_log" >"$container_ref/session"
# --edited はコンテナの中の picker にも伝える。応答に出ただけのパスは出さない
start_case <<<"$container_case"
out=$(run_pick --edited </dev/null)
[[ $out == *"エージェントが編集したファイルがありません"* ]] || {
  printf 'pick: container edits\n%s\n' "$out" >&2
  exit 1
}
start_case <<<"$container_case"
# マウントがなければ、どのパスもコンテナ内のパスとして出す
PICKER_TEST_MOUNTS=none expect_copied "no mounts" 'a\.ts' "$cws/src/a.ts:12"
start_case <<<"$container_case"
PICKER_TEST_MOUNTS=fail expect_explained "pick: container inspect failure" "devcontainer のマウントを読めません"
# dc-agent が SIGKILL で終わり、残ったトークンの PID が foreground にいなければホストのエージェントとして扱う
start_case <<<"$container_case"
PICKER_TEST_FOREGROUND=99 expect_explained "pick: stale dc-agent token" "セッションの会話ログが見つかりません"
expect_calls "pick: stale dc-agent token" <<<"pane get p1
pane process-info --pane p1"
for failure in fail invalid; do
  start_case <<<"$container_case"
  PICKER_TEST_FOREGROUND=$failure expect_explained "pick: process-info $failure" "ペインのプロセス情報を取得できません"
  expect_calls "pick: process-info $failure" <<<"pane get p1
pane process-info --pane p1"
done
# SessionStart でまだ参照が書かれていない場合と、参照先のログが未作成の場合
rm -- "$container_ref/session"
start_case <<<"$container_case"
expect_explained "pick: container log reference not registered yet" "セッションの会話ログが見つかりません"
printf '%s\n' "$test_dir/not-yet.jsonl" >"$container_ref/session"
start_case <<<"$container_case"
expect_explained "pick: container log not created yet" "セッションの会話ログが見つかりません"
# 親ディレクトリを探索できず見えないだけのログは、未作成ではなく取得の失敗にする。
# root は権限を無視して読めるので、見えなくなったときだけ確かめる
mkdir "$test_dir/locked"
cp "$container_claude_log" "$test_dir/locked/s.jsonl"
chmod a-x "$test_dir/locked"
ln -s locked/s.jsonl "$test_dir/locked-link.jsonl"
if [[ ! -e "$test_dir/locked/s.jsonl" ]]; then
  for log in "$test_dir/locked/s.jsonl" "$test_dir/locked-link.jsonl"; do
    printf '%s\n' "$log" >"$container_ref/session"
    start_case <<<"$container_case"
    expect_explained "pick: container log behind an unsearchable directory ($log)" "devcontainer のセッションの会話ログを取得できません"
  done
fi
# 祖先ごと未作成のログも同じ扱いにする
missing_logs=("$test_dir/no-project/s.jsonl")
ln -s no-project/s.jsonl "$test_dir/dangling.jsonl"
# devcontainer exec のモックはホストの stat を使う。macOS 標準の stat -L は
# リンク先に到達できないとリンク自体の情報を返す。
if ! stat -L -- "$test_dir/dangling.jsonl" >/dev/null 2>&1; then
  missing_logs+=("$test_dir/dangling.jsonl")
else
  printf '%s\n' 'pick: skipping dangling log case because stat -L falls back to the symlink'
fi
for log in "${missing_logs[@]}"; do
  printf '%s\n' "$log" >"$container_ref/session"
  start_case <<<"$container_case"
  expect_explained "pick: container log not created yet ($log)" "セッションの会話ログが見つかりません"
done
mkfifo "$test_dir/fifo.jsonl"
printf '%s\n' "$test_dir/fifo.jsonl" >"$container_ref/session"
start_case <<<"$container_case"
expect_explained "pick: container log is a FIFO" "devcontainer のセッションの会話ログを取得できません"
mkdir "$test_dir/unreadable.jsonl"
printf '%s\n' "$test_dir/unreadable.jsonl" >"$container_ref/session"
start_case <<<"$container_case"
expect_explained "pick: container log unreadable" "devcontainer のセッションの会話ログを取得できません" 2>/dev/null
[[ $(bash "$scripts/pick-agent-path.sh" --preview "$repo/vol/c.ts" "" container) == *'コンテナ内のパス'* ]]
# コンテナに jq がないことを、取得の失敗と区別できるよう stderr に出す
mkdir "$test_dir/no-jq"
no_jq_status=0
no_jq_out=$(PATH="$test_dir/no-jq" "$BASH" "$scripts/pick-agent-path.sh" --container-paths claude "$token" 2>&1) ||
  no_jq_status=$?
[[ $no_jq_status == 3 && $no_jq_out == 'jq が見つかりません' ]]

# 省略されたタイトルは前方一致で探す。同じタブに nvim がなければ、
# open-in-nvim.sh の 1 行目の cwd と workspace で新規タブを作る
start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1") codex_pane "Open tar..." ;;
  "pane list") printf '{"result":{"panes":[{"pane_id":"p1","focused":true,"cwd":"/work","workspace_id":"w1","tab_id":"t1"}]}}\n' ;;
  "pane process-info --pane p1") printf '{"result":{"process_info":{"foreground_processes":[]}}}\n' ;;
  "tab create "*) printf '{"result":{"root_pane":{"pane_id":"p9"}}}\n' ;;
  "pane run "*) ;;
  *) exit 9 ;;
  esac
}
EOF
FZF_KEY=ctrl-o FZF_PICK=a.ts run_pick </dev/null
expect_calls "pick: open in new tab" <<'EOF'
pane get p1
pane list
pane process-info --pane p1
tab create --workspace w1 --cwd /work --focus
EOF
jq -se --arg file "$repo/src/a.ts" \
  'last | .[0:3] == ["pane", "run", "p9"] and (.[3] | contains("+3 ") and contains($file))' \
  "$test_dir/calls.jsonl" >/dev/null

# nvim を探せなかったペインを nvim なしとみなすと、別の nvim で開いたり新規タブを作ったりしてしまう
start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1") codex_pane "Open tar..." ;;
  "pane list") printf '{"result":{"panes":[{"pane_id":"p1","focused":true,"cwd":"/work","workspace_id":"w1","tab_id":"t1"}]}}\n' ;;
  "pane process-info --pane p1") exit 42 ;;
  *) exit 9 ;;
  esac
}
EOF
if FZF_KEY=ctrl-o FZF_PICK=a.ts run_pick </dev/null; then exit 1; fi
expect_notified "pick: process-info failure" "Neovim で開けませんでした"

start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1") printf '{"result":{"pane":{"agent":"claude","agent_session":{"value":"s1"}}}}\n' ;;
  *) exit 9 ;;
  esac
}
EOF
FZF_PICK=justfile run_pick </dev/null
expect_calls "pick: copy" <<<"pane get p1"
[[ $(<"$test_dir/clipboard") == "$repo/justfile" ]]

# --- open-in-nvim.sh --resolve-only ---

start_case <<'EOF'
respond() {
  case "$1" in
  "pane list")
    printf '{"result":{"panes":[{"focused":true,"cwd":"/work/old","foreground_cwd":"/work/日本語 project","workspace_id":"w1","tab_id":"t1"}]}}\n'
    ;;
  *) exit 9 ;;
  esac
}
EOF
actual=$(PATH="$test_dir/bin:$PATH" bash "$scripts/open-in-nvim.sh" --resolve-only 'report $(probe).html')
[[ $actual == "/work/日本語 project/report \$(probe).html" ]]
expect_calls 'resolve-only: foreground cwd, no editor or tab' <<<'pane list'

: >"$test_dir/calls.jsonl"
actual=$(PATH="$test_dir/bin:$PATH" bash "$scripts/open-in-nvim.sh" --resolve-only '/tmp/report.html')
[[ $actual == /tmp/report.html ]]
expect_calls 'resolve-only: absolute path' <<<'pane list'

start_case <<'EOF'
respond() {
  case "$1" in
  "pane list") printf '{"result":{"panes":[{"focused":true,"cwd":"/work","workspace_id":"w1","tab_id":"t1"}]}}\n' ;;
  *) exit 9 ;;
  esac
}
EOF
actual=$(PATH="$test_dir/bin:$PATH" bash "$scripts/open-in-nvim.sh" --resolve-only report.html)
[[ $actual == /work/report.html ]]
expect_calls 'resolve-only: pane cwd fallback' <<<'pane list'

for response in '{"result":{"panes":[]}}' '{"result":{"panes":[{"focused":true}]}}'; do
  printf '%s\n' "$response" >"$test_dir/resolve-panes.json"
  start_case <<'EOF'
respond() { cat "$TEST_DIR/resolve-panes.json"; }
EOF
  if actual=$(PATH="$test_dir/bin:$PATH" bash "$scripts/open-in-nvim.sh" --resolve-only report.html); then
    echo 'resolve-only: missing pane or cwd succeeded' >&2
    exit 1
  fi
  [[ -z "$actual" ]]
done

start_case <<'EOF'
respond() { exit 7; }
EOF
if actual=$(PATH="$test_dir/bin:$PATH" bash "$scripts/open-in-nvim.sh" --resolve-only report.html); then
  echo 'resolve-only: Herdr failure succeeded' >&2
  exit 1
fi
[[ -z "$actual" ]]

# --- prompt-pick.sh ---

cat >"$test_dir/bin/fzf" <<'EOF'
#!/usr/bin/env bash
grep -m1 -E -- "${FZF_PICK:-}" || true
EOF
chmod +x "$test_dir/bin/fzf"
repo=$test_dir/prompt-repo
git init -q "$repo"
mkdir -p "$repo/.kokatsu/prompts" "$repo/sub"
printf 'レビューして\n2 行目\n' >"$repo/.kokatsu/prompts/review.md"
printf 'テストを書いて\n' >"$repo/.kokatsu/prompts/test.md"

run_prompt() {
  PATH="$test_dir/bin:$PATH" HERDR_ACTIVE_PANE_ID=p1 HERDR_ACTIVE_PANE_CWD=${2:-$repo/sub} \
    FZF_PICK=$1 bash "$scripts/prompt-pick.sh"
}
prompt_handler() {
  start_case <<EOF
respond() {
  case "\$1" in
  "pane get p1") printf '{"result":{"pane":{"agent":${1},"agent_status":"${3:-idle}"}}}\n' ;;
  "agent prompt p1 "*) ${2:-:} ;;
  *) return 1 ;;
  esac
}
EOF
}
# 最後の herdr / rex 呼び出しを JSON 配列で出力する
last_call() { jq -sc 'last' "$1"; }
expect_last_call() {
  local actual
  actual=$(last_call "$2")
  [[ "$actual" == "$3" ]] || {
    printf '%s: unexpected last call\n--- expected\n%s\n--- actual\n%s\n' "$1" "$3" "$actual" >&2
    exit 1
  }
}
expect_nothing_sent() {
  if jq -se 'any(.[]; .[0:2] == ["agent", "prompt"] or .[0:2] == ["pane", "send-keys"] or .[0:2] == ["pane", "send-text"])' \
    "$test_dir/calls.jsonl" >/dev/null; then
    printf '%s: sent to the pane\n' "$1" >&2
    exit 1
  fi
}
paste_of() { jq -cn --arg text $'\e[200~'"$1"$'\e[201~' '$text'; }

# サブディレクトリからでもリポジトリ直下の定義を読み、複数行のまま送る
prompt_handler '"claude"'
run_prompt review
expect_last_call 'prompt: send' "$test_dir/calls.jsonl" '["agent","prompt","p1","レビューして\n2 行目"]'
expect_no_notification 'prompt: send'

prompt_handler '"claude"' : blocked
if run_prompt review; then exit 1; fi
expect_nothing_sent 'prompt: blocked'
expect_notified 'prompt: blocked' 'エージェントが確認待ちです'

# 一覧を開いている間にエージェントが終了してシェルに戻ったら、シェルに送らない
start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1")
    if [[ -e "$TEST_DIR/agent-exited" ]]; then
      printf '{"result":{"pane":{"agent":null,"agent_status":"unknown"}}}\n'
    else
      touch "$TEST_DIR/agent-exited"
      printf '{"result":{"pane":{"agent":"claude","agent_status":"idle"}}}\n'
    fi
    ;;
  "agent prompt p1 "*) : ;;
  *) return 1 ;;
  esac
}
EOF
rm -f "$test_dir/agent-exited"
if run_prompt review; then exit 1; fi
expect_nothing_sent 'prompt: agent exited'
expect_notified 'prompt: agent exited' '起動元ペインのエージェントが見つかりません'

prompt_handler '"claude"'
run_prompt nomatch
expect_calls 'prompt: cancel' <<<'pane get p1'

prompt_handler null : unknown
run_prompt review
expect_calls 'prompt: not agent' <<<'pane get p1'
expect_notified 'prompt: not agent' 'エージェントのペインではありません'

prompt_handler '"codex"'
GIT_CEILING_DIRECTORIES=$test_dir run_prompt review "$test_dir"
expect_calls 'prompt: outside repo' <<<'pane get p1'
expect_notified 'prompt: outside repo' 'Git リポジトリの外です'

start_case <<'EOF'
respond() { return 1; }
EOF
if run_prompt review; then exit 1; fi
expect_calls 'prompt: pane get failure' <<<'pane get p1'
expect_notified 'prompt: pane get failure' 'ペイン情報を取得できません'

# message のない JSON エラーでも本文を空にせず、出力そのものを出す
prompt_handler '"claude"' "printf '{\"error\":{}}\n' >&2; return 1"
if run_prompt test; then exit 1; fi
jq -se 'any(.[]; .[0:5] == ["notification", "show", "プロンプトを送信できませんでした", "--body", "{\"error\":{}}"])' \
  "$test_dir/calls.jsonl" >/dev/null

prompt_handler '"claude"' "printf '{\"error\":{\"message\":\"pane p1 not found\"}}\n' >&2; return 1"
if run_prompt test; then exit 1; fi
jq -se 'any(.[]; . == ["notification", "show", "プロンプトを送信できませんでした", "--body", "pane p1 not found", "--sound", "none"])' \
  "$test_dir/calls.jsonl" >/dev/null

# --- send-agent-command.sh ---

run_agent_command() { HERDR_ACTIVE_PANE_ID=p1 bash "$scripts/send-agent-command.sh" "$1"; }
agent_command_handler() {
  start_case <<EOF
respond() {
  case "\$1" in
  "pane get p1") printf '{"result":{"pane":{"agent":${1},"agent_status":"${2:-idle}"}}}\n' ;;
  "agent prompt p1 "* | "pane send-keys p1 "*) : ;;
  *) return 1 ;;
  esac
}
EOF
}

agent_command_handler '"pi"'
run_agent_command new
expect_last_call 'agent command: pi new' "$test_dir/calls.jsonl" '["agent","prompt","p1","/new"]'

# Claude Code の /clear は書きかけを残したまま実行できるキーで送る
agent_command_handler '"claude"'
run_agent_command new
expect_last_call 'agent command: claude new' "$test_dir/calls.jsonl" '["pane","send-keys","p1","alt+8"]'

# /exit は書きかけを残さず終了するので、キーではなく入力として送る
agent_command_handler '"claude"'
run_agent_command quit
expect_last_call 'agent command: claude quit' "$test_dir/calls.jsonl" '["agent","prompt","p1","/exit"]'

agent_command_handler '"codex"' blocked
if run_agent_command new; then exit 1; fi
expect_nothing_sent 'agent command: blocked'
expect_notified 'agent command: blocked' 'エージェントが確認待ちです'

# シェルに送ると入力途中のコマンドごと実行されてしまう
agent_command_handler null unknown
run_agent_command quit
expect_calls 'agent command: not agent' <<<'pane get p1'
expect_notified 'agent command: not agent' 'エージェントのペインではありません'

# --- send_paths (path-send-yazi.sh) ---

send_repo=$test_dir/send-repo
mkdir -p "$send_repo"
run_yazi() {
  (cd / && HERDR_ACTIVE_PANE_ID=p1 HERDR_ACTIVE_PANE_CWD=$send_repo \
    bash "$scripts/path-send-yazi.sh" "$send_repo/a b.txt")
}
# $1: pane get の応答。fail なら失敗する
paths_case() {
  printf '%s\n' "$1" >"$test_dir/pane.json"
  start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1") [[ $(<"$TEST_DIR/pane.json") != fail ]] && cat "$TEST_DIR/pane.json" ;;
  "pane send-text p1 "*) : ;;
  *) return 1 ;;
  esac
}
EOF
}
pane_json() { jq -cn --argjson agent "$1" --arg state "${2:-idle}" '{result: {pane: {agent: $agent, agent_status: $state}}}'; }

paths_case "$(pane_json '"claude"')"
run_yazi
expect_last_call 'paths: claude' "$test_dir/calls.jsonl" '["pane","send-text","p1","@a b.txt "]'
# 送信先の判定と送る直前の確認で 1 回ずつ。直前の確認で名前と状態を別々に取得すると、
# その間にエージェントが入れ替わっても気付けない
[[ $(jq -s '[.[] | select(.[0:2] == ["pane", "get"])] | length' "$test_dir/calls.jsonl") == 2 ]]

paths_case "$(pane_json '"codex"')"
run_yazi
expect_last_call 'paths: codex' "$test_dir/calls.jsonl" '["pane","send-text","p1","a b.txt "]'

# 実際の Herdr はシェルのペインに agent を付けない
paths_case '{"result":{"pane":{"agent_status":"unknown","pane_id":"p1"}}}'
run_yazi
expect_last_call 'paths: shell' "$test_dir/calls.jsonl" '["pane","send-text","p1","a\\ b.txt "]'

# 確認待ちのエージェントへの入力は確認画面への回答になる
paths_case "$(pane_json '"claude"' blocked)"
if run_yazi; then exit 1; fi
expect_nothing_sent 'paths: blocked'
expect_notified 'paths: blocked' 'エージェントが確認待ちです'

# 取得できなければ、確認待ちのエージェントかもしれないのでシェルとして送らない
for response in fail '' '{}' '{"result":{"pane":{}}}' \
  '{"result":{"pane":{"agent_status":"blocked"}}}' \
  '{"result":{"pane":{"agent":"","agent_status":"blocked"}}}' \
  '{"result":{"pane":{"agent":false,"agent_status":"blocked"}}}'; do
  paths_case "$response"
  if run_yazi; then exit 1; fi
  expect_nothing_sent "paths: pane get ${response:-empty}"
  expect_notified "paths: pane get ${response:-empty}" 'ペイン情報を取得できません'
done

# 判定した後に別のエージェントへ変わったり終了したりしたら送らない。
# 送る直前の確認では名前と状態を同じ応答から読む
for after in "$(pane_json '"codex"')" '{"result":{"pane":{"agent_status":"unknown"}}}'; do
  printf '%s\n' "$after" >"$test_dir/pane-after.json"
  start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1")
    if [[ -e "$TEST_DIR/agent-changed" ]]; then
      cat "$TEST_DIR/pane-after.json"
    else
      touch "$TEST_DIR/agent-changed"
      printf '{"result":{"pane":{"agent":"claude","agent_status":"idle"}}}\n'
    fi
    ;;
  "pane send-text p1 "*) : ;;
  *) return 1 ;;
  esac
}
EOF
  rm -f "$test_dir/agent-changed"
  if run_yazi; then exit 1; fi
  expect_nothing_sent "paths: changed to $after"
  expect_notified "paths: changed to $after" '起動元ペインのエージェントが見つかりません'
done

# --- Rex (REX_ORIGIN_BLOCK) ---

cat >"$test_dir/bin/rex" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
jq -cn --args '$ARGS.positional' -- "$@" >>"$TEST_DIR/rex-calls.jsonl"
case "$1 $2 ${3:-}" in
"block call process") [[ $REX_TEST_PROCESS != fail ]] && printf '%s\n' "$REX_TEST_PROCESS" ;;
"block call program_status") [[ -n "$REX_TEST_STATUS" ]] && printf '%s\n' "$REX_TEST_STATUS" ;;
"block call program_resume_records") printf '%s\n' "${REX_TEST_RECORDS:-{\"records\":[]\}}" ;;
"block call title") jq -cn --arg title "${REX_TEST_TITLE:-}" '{title: $title}' ;;
"capture -s b1") printf '%s\n' "${REX_TEST_SCREEN:-}" ;;
"api call -s") printf '{"windows":[{"layout":{"block_id":"b1"}},{"layout":{"block_id":"b9"}}]}\n' ;;
esac
EOF
cat >"$test_dir/bin/osascript" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${@: -2:1}" >>"$TEST_DIR/rex-notified"
EOF
chmod +x "$test_dir/bin/rex" "$test_dir/bin/osascript"

# rex_case <foreground name> <argv0> <program status state>
# state が空なら program_status が失敗し、none なら状態の報告がない (records が空)
rex_case() {
  : >"$test_dir/rex-calls.jsonl"
  : >"$test_dir/rex-notified"
  REX_TEST_PROCESS=$(jq -cn --arg name "$1" --arg argv0 "$2" '{foreground: {name: $name, argv0: $argv0}}')
  case "$3" in
  '') REX_TEST_STATUS='' ;;
  none) REX_TEST_STATUS='{"records":[]}' ;;
  *) REX_TEST_STATUS=$(jq -cn --arg state "$3" '{records: [{state: $state}]}') ;;
  esac
  export REX_TEST_PROCESS REX_TEST_STATUS
}
run_rex_agent_command() {
  PATH="$test_dir/bin:$PATH" REX_ORIGIN_BLOCK=b1 bash "$scripts/send-agent-command.sh" "$1"
}
run_rex_copy() { PATH="$test_dir/bin:$PATH" REX_ORIGIN_BLOCK=b1 bash "$scripts/copy-last-output.sh"; }
rex_sent() { jq -sc '[.[] | select(.[0] == "send" or .[0] == "send-key")]' "$test_dir/rex-calls.jsonl"; }
# 貼り付けてから Enter を送ったことを確かめる
expect_rex_prompt() {
  local expected
  expected="[[\"send\",\"-s\",\"b1\",\"-b\",\"b1\",\"--\",$(paste_of "$2")],[\"send-key\",\"-s\",\"b1\",\"-b\",\"b1\",\"enter\"]]"
  [[ $(rex_sent) == "$expected" ]] || {
    printf '%s: unexpected input\n--- expected\n%s\n--- actual\n%s\n' "$1" "$expected" "$(rex_sent)" >&2
    exit 1
  }
}

# Nix の pi ランチャーは node を exec するので、プロセス名ではなく argv0 で判定する
rex_case node pi idle
run_rex_agent_command new
expect_rex_prompt 'rex: pi new' /new

rex_case codex /nix/store/x-codex/bin/codex idle
run_rex_agent_command quit
expect_rex_prompt 'rex: codex quit' /exit

rex_case claude claude idle
run_rex_agent_command new
expect_last_call 'rex: claude new' "$test_dir/rex-calls.jsonl" '["send-key","-s","b1","-b","b1","alt+8"]'

rex_case claude claude idle
run_rex_copy
expect_last_call 'rex: claude copy' "$test_dir/rex-calls.jsonl" '["send-key","-s","b1","-b","b1","alt+7"]'

rex_case node pi idle
run_rex_copy
expect_rex_prompt 'rex: pi copy' /copy

# 起動元のペインと cwd へ送り、Claude Code には @ 付きの相対パスを書きかけのまま入れる
mkdir -p "$test_dir/repo"
cat >"$test_dir/bin/save-clipboard-image" <<'EOF'
#!/usr/bin/env bash
mkdir -p .images && touch ".images/clip 1.png"
printf '%s\n' "$PWD/.images/clip 1.png"
EOF
chmod +x "$test_dir/bin/save-clipboard-image"
rex_case claude claude idle
(cd / && PATH="$test_dir/bin:$PATH" REX_ORIGIN_BLOCK=b1 REX_ORIGIN_CWD="$test_dir/repo" \
  bash "$scripts/paste-clipboard-image.sh")
expect_last_call 'rex: paste image' "$test_dir/rex-calls.jsonl" '["send","-s","b1","-b","b1","--","@.images/clip 1.png "]'

# 保存した後に送れなくても、保存の失敗とは伝えず、画像も残す
rm -rf "$test_dir/repo/.images"
rex_case claude claude blocked
if (cd / && PATH="$test_dir/bin:$PATH" REX_ORIGIN_BLOCK=b1 REX_ORIGIN_CWD="$test_dir/repo" \
  bash "$scripts/paste-clipboard-image.sh"); then exit 1; fi
[[ $(rex_sent) == '[]' && -f "$test_dir/repo/.images/clip 1.png" ]]
[[ $(<"$test_dir/rex-notified") == 'エージェントが確認待ちです' ]]

touch "$test_dir/repo/a b.txt"
rex_case codex codex idle
(cd / && FZF_PICK='a b' PATH="$test_dir/bin:$PATH" REX_ORIGIN_BLOCK=b1 REX_ORIGIN_CWD="$test_dir/repo" \
  bash "$scripts/path-pick-fzf.sh")
expect_last_call 'rex: path pick' "$test_dir/rex-calls.jsonl" '["send","-s","b1","-b","b1","--","a b.txt "]'

printf '#!/usr/bin/env bash\nexit 1\n' >"$test_dir/bin/save-clipboard-image"
rex_case claude claude idle
if PATH="$test_dir/bin:$PATH" REX_ORIGIN_BLOCK=b1 REX_ORIGIN_CWD="$test_dir/repo" \
  bash "$scripts/paste-clipboard-image.sh"; then exit 1; fi
[[ $(rex_sent) == '[]' ]] || {
  printf 'rex: paste image failure: unexpected input %s\n' "$(rex_sent)" >&2
  exit 1
}
grep -qx '画像を保存できませんでした' "$test_dir/rex-notified"

rex_case claude claude blocked
if run_rex_agent_command quit; then exit 1; fi
[[ $(rex_sent) == '[]' ]] || {
  printf 'rex: blocked: unexpected input %s\n' "$(rex_sent)" >&2
  exit 1
}
grep -qx 'エージェントが確認待ちです' "$test_dir/rex-notified"

# 状態を取得できなければ、確認待ちかもしれないので送らない
for status in '' none; do
  rex_case claude claude "$status"
  if run_rex_agent_command quit; then exit 1; fi
  [[ $(rex_sent) == '[]' ]] || {
    printf 'rex: status %s: unexpected input %s\n' "${status:-failure}" "$(rex_sent)" >&2
    exit 1
  }
  grep -qx 'エージェントの状態を取得できません' "$test_dir/rex-notified"
done

run_rex_yazi() {
  (cd / && PATH="$test_dir/bin:$PATH" REX_ORIGIN_BLOCK=b1 REX_ORIGIN_CWD="$test_dir/repo" \
    bash "$scripts/path-send-yazi.sh" "$test_dir/repo/a b.txt")
}

rex_case zsh zsh ''
run_rex_yazi
expect_last_call 'rex: paths shell' "$test_dir/rex-calls.jsonl" '["send","-s","b1","-b","b1","--","a\\ b.txt "]'

for status in blocked '' none; do
  rex_case claude claude "$status"
  if run_rex_yazi; then exit 1; fi
  [[ $(rex_sent) == '[]' ]] || {
    printf 'rex: paths status %s: unexpected input %s\n' "${status:-failure}" "$(rex_sent)" >&2
    exit 1
  }
done

# プロセスを取得できなければ、エージェントの有無が分からないので送らない
for process in fail '' '{}' '{"foreground":{}}'; do
  rex_case claude claude idle
  REX_TEST_PROCESS=$process
  if run_rex_yazi; then exit 1; fi
  [[ $(rex_sent) == '[]' ]] || {
    printf 'rex: paths process %s: unexpected input %s\n' "${process:-empty}" "$(rex_sent)" >&2
    exit 1
  }
  grep -qx 'ペイン情報を取得できません' "$test_dir/rex-notified"
done

# pick-agent-path.sh: Rex はエージェントの会話を Rex が控える再開コマンドとウィンドウのタイトルから引く
# prompt-pick.sh の節で差し替えた repo と fzf を、Ctrl-o を扱う形に戻す
repo=$test_dir/repo
cat >"$test_dir/bin/fzf" <<'EOF'
#!/usr/bin/env bash
for a; do [[ $a == *'print(ctrl-o)'* && ${FZF_KEY:-} == ctrl-o ]] && echo ctrl-o; done
grep -m"${FZF_COUNT:-1}" -E -- "${FZF_PICK:-}" || true
EOF
run_rex_pick() {
  PATH="$test_dir/bin:$PATH" REX_ORIGIN_BLOCK=b1 REX_ORIGIN_CWD="$repo" \
    CLAUDE_CONFIG_DIR="$test_dir/claude" CODEX_HOME="$test_dir/codex" \
    bash "$scripts/pick-agent-path.sh" "$@" </dev/null
}
rex_records() { jq -cn --args '{records: [{command: $ARGS.positional}]}' -- "$@"; }

jq -cn --arg cwd "$repo" '{type: "assistant", cwd: $cwd, message: {content: [{type: "text", text: "src/a.ts:7"}]}}' \
  >"$test_dir/claude/projects/x/rex-claude.jsonl"
rex_case claude claude idle
: >"$test_dir/clipboard"
REX_TEST_RECORDS=$(rex_records claude --resume rex-claude) FZF_PICK='a\.ts' run_rex_pick
[[ $(<"$test_dir/clipboard") == "$repo/src/a.ts:7" ]]

mkdir -p "$test_dir/pi-home/sessions/x"
cp "$pi_log" "$test_dir/pi-home/sessions/x/2026-10-13T00-00-00-000Z_rex-pi.jsonl"
rex_case node pi idle
: >"$test_dir/clipboard"
REX_TEST_RECORDS=$(rex_records pi --agent-dir "$test_dir/pi-home" --session rex-pi) \
  FZF_PICK='a\.ts' run_rex_pick
[[ $(<"$test_dir/clipboard") == "$repo/src/a.ts:17" ]]

# 最初のやり取りの前の Pi は再開コマンドを報告しない。最新のログで代用しない
rex_case node pi idle
out=$(run_rex_pick)
[[ $out == *"セッションの会話ログが見つかりません"* ]] || {
  printf 'rex pick: pi without records\n%s\n' "$out" >&2
  exit 1
}

rex_case codex codex idle
: >"$test_dir/clipboard"
REX_TEST_TITLE=Dup FZF_PICK='^c4[[:space:]]|justfile' run_rex_pick
[[ $(<"$test_dir/clipboard") == "$repo/justfile" ]]

# 同じウィンドウに nvim がなければ、起動元の cwd で新しいタブに開く。フォーカスは起動元に残す
rex_case claude claude idle
REX_TEST_RECORDS=$(rex_records claude --resume rex-claude) FZF_KEY=ctrl-o FZF_PICK='a\.ts' run_rex_pick
expect_last_call 'rex pick: new tab' "$test_dir/rex-calls.jsonl" \
  "$(jq -cn --arg cwd "$repo" --arg file "$repo/src/a.ts" '["run", "-s", "b1", "--focus=false", "--cwd", $cwd, "--", "nvim", "+7", $file]')"

# --edited: 応答に出たパスではなく、エージェントが編集したファイルを新しい順に出す。
# 成功の結果が記録された編集だけを出す。失敗した編集、結果のない (承認待ちや中断した) 編集、
# 実在しないパス、読んだだけのファイルは出さない
edits_dir=$test_dir/edits
mkdir -p "$edits_dir"
jq -cn --arg cwd "$repo" '
  {type: "assistant", cwd: $cwd, message: {content: [{type: "text", text: "src/tool.ts"},
    {type: "tool_use", id: "t1", name: "Edit", input: {file_path: "\($cwd)/app.py"}},
    {type: "tool_use", id: "t2", name: "Read", input: {file_path: "\($cwd)/src/tool.ts"}}]}},
  {type: "assistant", cwd: $cwd, message: {content: [
    {type: "tool_use", id: "t3", name: "Write", input: {file_path: "\($cwd)/gone.ts"}},
    {type: "tool_use", id: "t4", name: "MultiEdit", input: {file_path: "\($cwd)/src/a.ts"}},
    {type: "tool_use", id: "t-failed", name: "Edit", input: {file_path: "\($cwd)/justfile"}},
    {type: "tool_use", id: "t-pending", name: "Edit", input: {file_path: "\($cwd)/src/thinking.ts"}}]}},
  {type: "user", message: {content: [
    {type: "tool_result", tool_use_id: "t1"}, {type: "tool_result", tool_use_id: "t2"},
    {type: "tool_result", tool_use_id: "t3"}, {type: "tool_result", tool_use_id: "t4", is_error: false},
    {type: "tool_result", tool_use_id: "t-failed", is_error: true}]}}
' >"$edits_dir/claude.jsonl"
jq -cn --arg cwd "$repo" '
  {type: "session_meta", payload: {id: "e1", cwd: $cwd}},
  {type: "event_msg", payload: {type: "item_completed", item: {type: "FileChange", status: "completed",
    changes: {("\($cwd)/app.py"): {type: "update"}}}}},
  {type: "event_msg", payload: {type: "item_completed", item: {type: "FileChange", status: "failed",
    changes: {("\($cwd)/justfile"): {type: "update"}}}}},
  {type: "event_msg", payload: {type: "item_completed", item: {type: "FileChange", status: "completed",
    changes: {("\($cwd)/src/old.ts"): {type: "update", move_path: "\($cwd)/src/a.ts"}}}}}
' >"$edits_dir/codex.jsonl"
jq -cn --arg cwd "$repo" '
  {type: "session", version: 3, cwd: $cwd},
  {type: "message", message: {role: "assistant", content: [
    {type: "toolCall", id: "t1", name: "edit", arguments: {path: "@app.py"}},
    {type: "toolCall", id: "t2", name: "read", arguments: {path: "src/tool.ts"}},
    {type: "toolCall", id: "t3", name: "write", arguments: {path: "src/a.ts"}},
    {type: "toolCall", id: "t-failed", name: "edit", arguments: {path: "justfile"}},
    {type: "toolCall", id: "t-pending", name: "edit", arguments: {path: "src/thinking.ts"}}]}},
  {type: "message", message: {role: "toolResult", toolCallId: "t1", isError: false}},
  {type: "message", message: {role: "toolResult", toolCallId: "t2", isError: false}},
  {type: "message", message: {role: "toolResult", toolCallId: "t3", isError: false}},
  {type: "message", message: {role: "toolResult", toolCallId: "t-failed", isError: true}}
' >"$edits_dir/pi.jsonl"
expected=$(printf '%s\t\t%s\n' "$repo/src/a.ts" src/a.ts "$repo/app.py" app.py)
for agent in claude codex pi; do
  actual=$(PICK_AGENT_EDITS=1 bash "$scripts/pick-agent-path.sh" --list "$agent" "$edits_dir/$agent.jsonl")
  if [[ "$actual" != "$expected" ]]; then
    printf 'pick edits: %s\n--- expected\n%s\n--- actual\n%s\n' "$agent" "$expected" "$actual" >&2
    exit 1
  fi
done

rex_case claude claude idle
: >"$test_dir/clipboard"
cp "$edits_dir/claude.jsonl" "$test_dir/claude/projects/x/rex-edits.jsonl"
REX_TEST_RECORDS=$(rex_records claude --resume rex-edits) FZF_PICK='app' run_rex_pick --edited
[[ $(<"$test_dir/clipboard") == "$repo/app.py" ]]

# 通常の一覧は、応答に出たパスに、まだ出ていない編集したファイルを続ける
jq -cn --arg cwd "$repo" '{type: "assistant", cwd: $cwd, message: {content: [{type: "text", text: "app.py:3"}]}}' |
  cat "$edits_dir/claude.jsonl" - >"$test_dir/claude/projects/x/rex-mixed.jsonl"
actual=$(bash "$scripts/pick-agent-path.sh" --list claude "$test_dir/claude/projects/x/rex-mixed.jsonl")
expected=$(printf '%s\t%s\t%s\n' "$repo/app.py" 3 app.py:3 "$repo/src/tool.ts" "" src/tool.ts "$repo/src/a.ts" "" src/a.ts)
if [[ "$actual" != "$expected" ]]; then
  printf 'pick: replies and edits\n--- expected\n%s\n--- actual\n%s\n' "$expected" "$actual" >&2
  exit 1
fi
# 複数選んだパスは改行区切りでコピーする
rex_case claude claude idle
REX_TEST_RECORDS=$(rex_records claude --resume rex-mixed) FZF_COUNT=3 run_rex_pick
[[ $(<"$test_dir/clipboard") == "$repo/app.py:3"$'\n'"$repo/src/tool.ts"$'\n'"$repo/src/a.ts" ]]

rex_case claude claude idle
out=$(REX_TEST_RECORDS=$(rex_records claude --resume rex-claude) run_rex_pick --edited)
[[ $out == *"エージェントが編集したファイルがありません"* ]] || {
  printf 'rex pick: no edits\n%s\n' "$out" >&2
  exit 1
}

# Rex の Ctrl+Shift+Q / Ctrl+Shift+R: 画面の候補を新しい順に重複なく並べ、選んだものをコピーする。
# この fzf は受け取った候補を記録し、FZF_PICK に一致する行がなければ Esc と同じく 130 で終わる
mkdir -p "$test_dir/quick-bin"
cat >"$test_dir/quick-bin/fzf" <<'EOF'
#!/usr/bin/env bash
tee "$TEST_DIR/fzf-input" | grep -m1 -E -- "${FZF_PICK:-}" || exit 130
EOF
chmod +x "$test_dir/quick-bin/fzf"
uuid=0b1c2d3e-4f50-6172-8394-a5b6c7d8e9f0
export REX_TEST_SCREEN="old https://example.com/a and /etc/hosts
See https://example.org/b, then /tmp/config.json.
https://example.org/path。次に src/main.rs:12 と .config/rex/init.lua:93 を見る
cd /tmp/dir/.. or ../
nono-agent --allow . claude --resume $uuid
codex resume $uuid
new https://example.com/a ./src/b.ts:12 ~/notes.md 1a2b3c4d 10.0.0.1"
run_quick_select() {
  PATH="$test_dir/quick-bin:$test_dir/bin:$PATH" REX_ORIGIN_BLOCK=b1 \
    bash "$rex_scripts/quick-select.sh" "$@" </dev/null >/dev/null
}
expect_candidates() {
  local expected
  expected=$(cat)
  [[ $(<"$test_dir/fzf-input") == "$expected" ]] || {
    printf 'quick select: %s\n--- expected\n%s\n--- actual\n%s\n' "$1" "$expected" "$(<"$test_dir/fzf-input")" >&2
    exit 1
  }
}
FZF_PICK=hosts run_quick_select
[[ $(<"$test_dir/clipboard") == /etc/hosts ]]
expect_candidates default <<EOF
10.0.0.1
1a2b3c4d
~/notes.md
./src/b.ts:12
https://example.com/a
$uuid
/tmp/dir/..
.config/rex/init.lua:93
src/main.rs:12
https://example.org/path
/tmp/config.json
https://example.org/b
/etc/hosts
EOF
FZF_PICK=nono run_quick_select --resume
[[ $(<"$test_dir/clipboard") == "nono-agent --allow . claude --resume $uuid" ]]
expect_candidates resume <<EOF
codex resume $uuid
nono-agent --allow . claude --resume $uuid
EOF
# 選ばずに閉じたときと候補がないときは、クリップボードをそのままにする
printf keep >"$test_dir/clipboard"
FZF_PICK=no-such-candidate run_quick_select
REX_TEST_SCREEN='nothing here' run_quick_select --resume
[[ $(<"$test_dir/clipboard") == keep ]]

printf 'herdr script tests passed\n'

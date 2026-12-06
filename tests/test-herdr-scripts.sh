#!/usr/bin/env bash
set -eEuo pipefail
trap 'printf "line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

repo_root=$(git rev-parse --show-toplevel)
scripts="$repo_root/.config/herdr/scripts"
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

split() { printf '{"result":{"pane":{"pane_id":"%s"}}}\n' "$1"; }
# move <新しい pane_id> <移動先 tab_id> [作成されたタブ]
moved() {
  jq -cn --arg pane "$1" --arg tab "$2" --arg created "${3:-}" '{result: {move_result: {
    changed: true, pane: {pane_id: $pane}, target_layout: {tab_id: $tab},
    created_tab: (if $created == "" then null else {tab_id: $created} end)}}}'
}
unchanged() { printf '{"result":{"move_result":{"changed":false}}}\n'; }
export -f split moved unchanged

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

layout() {
  jq -cn --arg tab "${1:-t1}" --argjson zoomed "${2:-false}" \
    --argjson panes "$(<"$TEST_DIR/$3.json")" --argjson splits "${4:-[]}" \
    '{result: {layout: {tab_id: $tab, zoomed: $zoomed, panes: $panes, splits: $splits}}}'
}
export -f layout
cat >"$test_dir/single.json" <<'EOF'
[{"pane_id":"p1","rect":{"x":0,"y":0,"width":20}}]
EOF
cat >"$test_dir/stacked.json" <<'EOF'
[{"pane_id":"p1","rect":{"x":0,"y":0,"width":20}},{"pane_id":"p2","rect":{"x":0,"y":5,"width":20}}]
EOF

run_three() { HERDR_ACTIVE_PANE_ID=${2:-p1} bash "$scripts/three-pane-layout.sh" "$1"; }

# --- three-pane-layout.sh ---

start_case <<'EOF'
respond() {
  case "$1" in
  "pane layout --pane p1") layout t1 false single ;;
  "pane split p1 --direction right "*) split p2 ;;
  "pane split p1 --direction down "*) split p3 ;;
  *) exit 9 ;;
  esac
}
EOF
run_three full-right
expect_calls "three: single full-right" <<'EOF'
pane layout --pane p1
pane split p1 --direction right --ratio 0.5 --no-focus
pane split p1 --direction down --ratio 0.5 --no-focus
EOF

start_case <<'EOF'
respond() {
  case "$1" in
  "pane layout --pane p1") layout t1 false single ;;
  "pane split p1 --direction right "*) split p2 ;;
  "pane swap --source-pane p1 --target-pane p2") printf '{"result":{"swap":{"changed":true}}}\n' ;;
  "pane split p1 --direction down "*) split p3 ;;
  *) exit 9 ;;
  esac
}
EOF
run_three full-left
expect_calls "three: single full-left" <<'EOF'
pane layout --pane p1
pane split p1 --direction right --ratio 0.5 --no-focus
pane swap --source-pane p1 --target-pane p2
pane split p1 --direction down --ratio 0.5 --no-focus
EOF

start_case <<'EOF'
respond() { layout t1 true single; }
EOF
run_three full-left
expect_calls "three: zoomed" <<<"pane layout --pane p1"
expect_notified "three: zoomed" "3ペインレイアウトを適用できません"

start_case <<'EOF'
respond() { layout t1 false stacked '[{"direction":"right"}]'; }
EOF
run_three full-left
expect_calls "three: side by side" <<<"pane layout --pane p1"
jq -se 'any(.[]; .[3] == "--body" and (.[4] | contains("左右2分割")))' \
  "$test_dir/calls.jsonl" >/dev/null

start_case <<'EOF'
respond() {
  case "$1" in
  "pane layout --pane p2") layout t1 false stacked '[{"direction":"down"}]' ;;
  "pane move p2 --new-tab --no-focus") moved p3 t9 t9 ;;
  "pane split p1 --direction right "*) split p4 ;;
  "pane move p3 --tab t1 --target-pane p1 --split down --ratio 0.5 --focus") moved p5 t1 ;;
  *) exit 9 ;;
  esac
}
EOF
run_three full-right p2
expect_calls "three: stacked full-right" <<'EOF'
pane layout --pane p2
pane move p2 --new-tab --no-focus
pane split p1 --direction right --ratio 0.5 --no-focus
pane move p3 --tab t1 --target-pane p1 --split down --ratio 0.5 --focus
EOF

# 上ペインを元タブへ戻す移動が拒否されたら、EXIT trap が上・下ペインを元タブへ戻す
start_case <<'EOF'
respond() {
  case "$1" in
  "pane layout --pane p1") layout t1 false stacked '[{"direction":"down"}]' ;;
  "pane move p2 --new-tab --no-focus") moved p3 t9 t9 ;;
  "pane split p1 --direction right "*) split p4 ;;
  "pane move p1 --tab t9 --target-pane p3 --split right --ratio 0.5 --focus") moved p5 t9 ;;
  "pane move p5 --tab t1 --target-pane p4 --split right --ratio 0.5 --focus") unchanged ;;
  "pane move p5 --tab t1 --target-pane p4 --split right --ratio 0.5 --no-focus") moved p6 t1 ;;
  "pane move p3 --tab t1 --target-pane p6 --split down --ratio 0.5 --no-focus") moved p7 t1 ;;
  *) exit 9 ;;
  esac
}
EOF
if run_three full-left 2>/dev/null; then
  printf 'three: rejected move unexpectedly succeeded\n' >&2
  exit 1
fi
expect_calls "three: restore after rejected move" <<'EOF'
pane layout --pane p1
pane move p2 --new-tab --no-focus
pane split p1 --direction right --ratio 0.5 --no-focus
pane move p1 --tab t9 --target-pane p3 --split right --ratio 0.5 --focus
pane move p5 --tab t1 --target-pane p4 --split right --ratio 0.5 --focus
pane move p5 --tab t1 --target-pane p4 --split right --ratio 0.5 --no-focus
pane move p3 --tab t1 --target-pane p6 --split down --ratio 0.5 --no-focus
EOF
expect_no_notification "three: restore after rejected move"

# 戻す移動も拒否され、どちらも一時タブに残ったら手動での復旧を通知する
start_case <<'EOF'
respond() {
  case "$1" in
  "pane layout --pane p1") layout t1 false stacked '[{"direction":"down"}]' ;;
  "pane layout --pane "*) layout t9 false single ;;
  "pane move p2 --new-tab --no-focus") moved p3 t9 t9 ;;
  "pane split p1 --direction right "*) split p4 ;;
  "pane move p1 --tab t9 "*) moved p5 t9 ;;
  "pane move "*) unchanged ;;
  *) exit 9 ;;
  esac
}
EOF
if run_three full-left 2>/dev/null; then
  printf 'three: failed restore unexpectedly succeeded\n' >&2
  exit 1
fi
expect_notified "three: failed restore" "ペインを元のタブへ戻せませんでした"
jq -se 'any(.[]; . == ("pane move p3 --tab t1 --target-pane p4 --split down --ratio 0.5 --no-focus" | split(" ")))' \
  "$test_dir/calls.jsonl" >/dev/null

# --- four-pane-layout.sh ---

run_four() { HERDR_ACTIVE_PANE_ID=p1 bash "$scripts/four-pane-layout.sh"; }

start_case <<'EOF'
respond() {
  case "$1" in
  "pane layout --pane p1") layout t1 false single ;;
  "pane split p1 --direction right "*) split p2 ;;
  "pane split "*) split px ;;
  *) exit 9 ;;
  esac
}
EOF
run_four
expect_calls "four: single" <<'EOF'
pane layout --pane p1
pane split p1 --direction right --ratio 0.5 --no-focus
pane split p1 --direction down --ratio 0.75 --no-focus
pane split p2 --direction down --ratio 0.5 --no-focus
EOF

cat >"$test_dir/four.json" <<'EOF'
[{"pane_id":"p1","rect":{"x":0,"y":0,"width":10}},{"pane_id":"p2","rect":{"x":0,"y":5,"width":10}},{"pane_id":"p3","rect":{"x":10,"y":0,"width":10}},{"pane_id":"p4","rect":{"x":10,"y":5,"width":10}}]
EOF
cat >"$test_dir/shell.json" <<'EOF'
{"result":{"process_info":{"shell_pid":1,"foreground_processes":[{"pid":1,"name":"zsh"}]}}}
EOF
cat >"$test_dir/codex.json" <<'EOF'
{"result":{"process_info":{"shell_pid":1,"foreground_processes":[{"pid":2,"name":"codex"}]}}}
EOF

# 右上は素のシェルなので claude を起動し、右下は codex が動いているので触らない
start_case <<'EOF'
respond() {
  case "$1" in
  "pane layout --pane p1") layout t1 false four ;;
  "pane process-info --pane p3") cat "$TEST_DIR/shell.json" ;;
  "pane process-info --pane p4") cat "$TEST_DIR/codex.json" ;;
  "pane run p3  claude") ;;
  *) exit 9 ;;
  esac
}
EOF
run_four
expect_calls "four: start missing agent" <<'EOF'
pane layout --pane p1
pane process-info --pane p3
pane process-info --pane p4
EOF
jq -se 'any(.[]; . == ["pane", "run", "p3", " claude"])' "$test_dir/calls.jsonl" >/dev/null

# 右上の判定に失敗しても、右下の codex 起動は続ける
start_case <<'EOF'
respond() {
  case "$1" in
  "pane layout --pane p1") layout t1 false four ;;
  "pane process-info --pane p3") exit 1 ;;
  "pane process-info --pane p4") cat "$TEST_DIR/shell.json" ;;
  "pane run p4  codex") ;;
  *) exit 9 ;;
  esac
}
EOF
run_four
expect_notified "four: process-info failure" "claude の起動判定に失敗しました"
jq -se 'any(.[]; . == ["pane", "run", "p4", " codex"])' "$test_dir/calls.jsonl" >/dev/null

start_case <<'EOF'
respond() { layout t1 false stacked; }
EOF
run_four
expect_calls "four: unsupported" <<<"pane layout --pane p1"
expect_notified "four: unsupported" "4ペインレイアウトを適用できません"

# --- close-pane-confirm.sh ---

run_close() { HERDR_ACTIVE_PANE_ID=p1 bash "$scripts/close-pane-confirm.sh"; }

start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1") printf '{"result":{"pane":{"agent_status":"idle"}}}\n' ;;
  "pane close p1") ;;
  *) exit 9 ;;
  esac
}
EOF
run_close
expect_calls "close: idle" <<'EOF'
pane get p1
pane close p1
EOF

start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1") printf '{"result":{"pane":{"agent_status":"working","terminal_title_stripped":"t"}}}\n' ;;
  "plugin pane open "*) ;;
  *) exit 9 ;;
  esac
}
EOF
run_close
jq -se 'last | .[0:3] == ["plugin", "pane", "open"] and index("TARGET_STATUS=working") != null' \
  "$test_dir/calls.jsonl" >/dev/null

start_case <<'EOF'
respond() { exit 1; }
EOF
if run_close; then
  printf 'close: failed pane get unexpectedly succeeded\n' >&2
  exit 1
fi
expect_calls "close: pane get failure" <<<"pane get p1"
expect_notified "close: pane get failure" "ペイン情報の取得に失敗しました"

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

# fzf は FZF_PICK に一致する最初の行を選び、--expect があれば FZF_KEY を押したキーとして返す。
# open-in-nvim.sh は HERDR_BIN_PATH を使わず herdr を直接呼ぶので、偽 herdr を PATH の先頭に置く
cat >"$test_dir/bin/fzf" <<'EOF'
#!/usr/bin/env bash
for a; do [[ $a == --expect* ]] && printf '%s\n' "${FZF_KEY:-}"; done
grep -m1 -E -- "${FZF_PICK:-}" || true
EOF
cat >"$test_dir/bin/xsel" <<'EOF'
#!/usr/bin/env bash
cat >"$TEST_DIR/clipboard"
EOF
cp "$test_dir/bin/xsel" "$test_dir/bin/pbcopy"
# herdr-nvim は受け取ったクリックの環境変数を記録し、HERDR_NVIM_STATUS (既定 1) で終わる
cat >"$test_dir/bin/herdr-nvim" <<'EOF'
#!/usr/bin/env bash
jq -cn --args '$ARGS.positional' -- "$@" "$HERDR_PLUGIN_CLICKED_URL" \
  "$HERDR_PANE_ID" "$HERDR_TAB_ID" "$HERDR_WORKSPACE_ID" >"$TEST_DIR/herdr-nvim.json"
exit "${HERDR_NVIM_STATUS:-1}"
EOF
chmod +x "$test_dir/bin/fzf" "$test_dir/bin/xsel" "$test_dir/bin/pbcopy" "$test_dir/bin/herdr-nvim"

run_pick() {
  PATH="$test_dir/bin:$PATH" HERDR_ACTIVE_PANE_ID=p1 \
    CLAUDE_CONFIG_DIR="$test_dir/claude" CODEX_HOME="$test_dir/codex" \
    bash "$scripts/pick-agent-path.sh"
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
expect_explained "pick: no paths" "応答に実在するパスがありません"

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
FZF_PICK='^c4[[:space:]]|justfile' FZF_KEY=ctrl-y run_pick </dev/null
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
FZF_PICK='a\.ts' FZF_KEY=ctrl-y run_pick </dev/null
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
[[ $* == 'env DOTFILES_PICK_REALPATH=1 bash -s -- --codex-'* ||
  $* == 'env DOTFILES_PICK_REALPATH=1 bash -s -- --container-paths '* ]]
CODEX_HOME="$TEST_DIR/container-codex" exec "$@"
EOF
cat >"$test_dir/bin/docker" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
"ps -q --filter label=devcontainer.local_folder=$TEST_DIR/repo --filter label=devcontainer.config_file=$TEST_DIR/repo/.devcontainer/devcontainer.json")
  [[ -n ${PICKER_TEST_LEGACY:-} ]] || printf 'dc1\ndc2\n'
  ;;
"ps --filter label=devcontainer.local_folder=$TEST_DIR/repo --format {{.ID}}\t{{.Label \"devcontainer.config_file\"}}")
  if [[ $PICKER_TEST_LEGACY == other-first ]]; then
    printf 'dc0\t/other/devcontainer.json\ndc1\t\n'
  else
    printf 'dc1\t\ndc0\t/other/devcontainer.json\n'
  fi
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
  FZF_PICK=$2 FZF_KEY=ctrl-y run_pick </dev/null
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
FZF_PICK='c\.ts' expect_explained "pick: container volume" "ホストから開けないコンテナ内のパスです"
expect_copied "tmpfs over the workspace" 'dist/build\.js' "$cws/dist/build.js"
: >"$test_dir/calls.jsonl"
FZF_PICK='dist/build\.js' expect_explained "pick: container tmpfs" "ホストから開けないコンテナ内のパスです"

export PICKER_TEST_AGENT=claude
printf '%s\n' "$container_claude_log" >"$container_ref/session"
start_case <<<"$container_case"
# マウントがなければ、どのパスもコンテナ内のパスとして出す
PICKER_TEST_MOUNTS=none expect_copied "no mounts" 'a\.ts' "$cws/src/a.ts:12"
# config_file ラベルのない古い形式のコンテナも探す。devcontainer exec と同じく先頭の候補だけを見て、
# それが別の設定のコンテナ (dc0) なら後ろの候補は選ばない
start_case <<<"$container_case"
PICKER_TEST_LEGACY=1 expect_copied "legacy labels" 'a\.ts' "$repo/src/a.ts:12"
start_case <<<"$container_case"
PICKER_TEST_LEGACY=other-first expect_explained "pick: legacy labels behind another config" "devcontainer のコンテナが動いていません"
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

# 省略されたタイトルは前方一致で探す。同じタブに nvim がなければ herdr-nvim の
# サイドバーで開き、新規タブは作らない
pick_without_nvim_case() {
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
}
pick_without_nvim_case
HERDR_NVIM_STATUS=0 FZF_PICK=a.ts run_pick </dev/null
expect_calls "pick: open in sidebar" <<'EOF'
pane get p1
pane list
pane process-info --pane p1
EOF
jq -e --arg url "file://$repo/src/a.ts:3" '. == ["open-link", $url, "p1", "t1", "w1"]' \
  "$test_dir/herdr-nvim.json" >/dev/null

# サイドバーでも開けなければ、open-in-nvim.sh の 1 行目の cwd と workspace で新規タブを作る
pick_without_nvim_case
FZF_PICK=a.ts run_pick </dev/null
expect_calls "pick: open in new tab" <<'EOF'
pane get p1
pane list
pane process-info --pane p1
tab create --workspace w1 --cwd /work --focus
EOF
jq -se --arg file "$repo/src/a.ts" \
  'last | .[0:3] == ["pane", "run", "p9"] and (.[3] | contains("+3 ") and contains($file))' \
  "$test_dir/calls.jsonl" >/dev/null

start_case <<'EOF'
respond() {
  case "$1" in
  "pane get p1") printf '{"result":{"pane":{"agent":"claude","agent_session":{"value":"s1"}}}}\n' ;;
  *) exit 9 ;;
  esac
}
EOF
FZF_PICK=justfile FZF_KEY=ctrl-y run_pick </dev/null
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

# --- search-target.sh ---

export REAL_FZF
REAL_FZF=$(command -v fzf)
mkdir -p "$test_dir/config/herdr"
cat >"$test_dir/config/herdr/search-colors.json" <<'EOF'
{"peach":[250,179,135],"blue":[137,180,250],"yellow":[249,226,175],"red":[243,139,168],"green":[166,227,161],"overlay1":[127,132,156],"subtext0":[166,173,200]}
EOF
cat >"$test_dir/bin/fzf" <<'EOF'
#!/usr/bin/env bash
cat >"$TEST_DIR/search-targets.tsv"
if [[ -n ${FZF_STATUS:-} ]]; then exit "$FZF_STATUS"; fi
exec "$REAL_FZF" "$@" --filter="$FZF_PICK" <"$TEST_DIR/search-targets.tsv"
EOF
# ソケット API への要求も calls.jsonl に `socket <method> <pane_id>` として記録する
cat >"$test_dir/bin/socat" <<'EOF'
#!/usr/bin/env bash
[[ "$*" == "- UNIX-CONNECT:$HERDR_SOCKET_PATH" ]] || exit 9
jq -c '["socket", .method, .params.pane_id]' >>"$TEST_DIR/calls.jsonl"
if [[ ${FOCUS_STATUS:-0} == 0 ]]; then
  printf '{"id":"search-target","result":{"type":"pane_info"}}\n'
else
  printf '{"id":"search-target","error":{"code":"pane_not_found"}}\n'
fi
EOF
chmod +x "$test_dir/bin/fzf" "$test_dir/bin/socat"

cat >"$test_dir/search-snapshot.json" <<'EOF'
{"result":{"snapshot":{
  "workspaces":[{"workspace_id":"w1","label":"開発"},{"workspace_id":"w2","label":"dotfiles"}],
  "tabs":[
    {"workspace_id":"w1","tab_id":"w1:t1","label":"[1] API","agent_status":"working"},
    {"workspace_id":"w2","tab_id":"w2:t1","label":"[1] 設定","agent_status":"idle"},
    {"workspace_id":"w2","tab_id":"w2:t2","label":"[2] シェル"}],
  "panes":[
    {"workspace_id":"w1","pane_id":"w1:p1","tab_id":"w1:t1","cwd":"/work/old","agent_status":"unknown"},
    {"workspace_id":"w1","pane_id":"w1:p2","tab_id":"w1:t1","cwd":"/work/old","foreground_cwd":"/work/日本語 project",
      "agent":"claude","agent_status":"blocked","terminal_title_stripped":"日本語の設計レビュー"},
    {"workspace_id":"w2","pane_id":"w2:p1","tab_id":"w2:t1","cwd":"/work/dotfiles","agent":"codex","agent_status":"done"},
    {"workspace_id":"w2","pane_id":"w2:p2","tab_id":"w2:t2","cwd":"/work/shell","agent_status":"unknown"},
    {"workspace_id":"w2","pane_id":"w2:p3","tab_id":"w2:t2","cwd":"/work/背景 dir","agent_status":"unknown"}],
  "agents":[]
}}}
EOF

search_handler() {
  start_case <<'EOF'
respond() {
  case "$1" in
  "api snapshot") cat "$TEST_DIR/search-snapshot.json" ;;
  "pane read "*)
    [[ ${READ_STATUS:-0} == 0 ]] || return "$READ_STATUS"
    printf 'テスト用の端末出力\n次の行\n'
    ;;
  *) exit 9 ;;
  esac
}
EOF
}
run_search() {
  HERDR_SOCKET_PATH="$test_dir/herdr.sock" XDG_CONFIG_HOME="$test_dir/config" PATH="$test_dir/bin:$PATH" \
    bash "$scripts/search-target.sh"
}

search_handler
FZF_PICK="'/work/old" run_search
expect_calls 'search: shell pane in a split tab' <<'EOF'
api snapshot
socket pane.focus w1:p1
EOF
(($(wc -l <"$test_dir/search-targets.tsv") == 5))
[[ $(cut -f1 "$test_dir/search-targets.tsv" | sort | uniq -d) == "" ]]
awk -F '\t' '$1 == "w1:p2" && $7 == "/work/日本語 project" {found=1} END {exit !found}' \
  "$test_dir/search-targets.tsv"

search_handler
FZF_PICK="'背景" run_search
expect_calls 'search: shell pane in another workspace by cwd' <<'EOF'
api snapshot
socket pane.focus w2:p3
EOF

search_handler
FZF_PICK="'blocked" run_search
expect_calls 'search: colored state remains searchable and preserves target ID' <<'EOF'
api snapshot
socket pane.focus w1:p2
EOF

search_handler
FZF_PICK="'設計レビュー" run_search
expect_calls 'search: Japanese agent title' <<'EOF'
api snapshot
socket pane.focus w1:p2
EOF

search_handler
FZF_PICK="'codex" run_search
expect_calls 'search: agent without title' <<'EOF'
api snapshot
socket pane.focus w2:p1
EOF

search_handler
preview=$(bash "$scripts/search-target.sh" --preview "$test_dir/search-snapshot.json" w1:p2)
[[ "$preview" == *'ワークスペース: 開発'* ]]
[[ "$preview" == *'タブ: [1] API'* ]]
[[ "$preview" == *'作業名: 日本語の設計レビュー'* ]]
[[ "$preview" == *'状態: claude / blocked'* ]]
[[ "$preview" == *'ディレクトリ: /work/日本語 project'* ]]
[[ "$preview" == *$'テスト用の端末出力\n次の行'* ]]
expect_calls 'search: agent preview reads without focusing' <<<'pane read w1:p2 --source recent --lines 50 --format text --raw'

search_handler
preview=$(bash "$scripts/search-target.sh" --preview "$test_dir/search-snapshot.json" w2:p3)
[[ "$preview" == *'状態: shell'* ]]
[[ "$preview" == *'ディレクトリ: /work/背景 dir'* ]]
expect_calls 'search: shell preview' <<<'pane read w2:p3 --source recent --lines 50 --format text --raw'

search_order() {
  XDG_CONFIG_HOME="$test_dir/config" bash "$scripts/search-target.sh" --list "$test_dir/search-snapshot.json" "$1" |
    cut -f1 | paste -sd ' ' -
}
[[ $(search_order default) == 'w1:p1 w1:p2 w2:p1 w2:p2 w2:p3' ]]
[[ $(search_order priority) == 'w1:p2 w2:p1 w1:p1 w2:p2 w2:p3' ]]
toggle=$(FZF_PROMPT='作業を検索> ' bash "$scripts/search-target.sh" --toggle "$test_dir/search-snapshot.json")
[[ $toggle == 'change-prompt(作業を検索 [要対応優先]> )+reload(bash '*' --list '*' priority)' ]]
toggle=$(FZF_PROMPT='作業を検索 [要対応優先]> ' bash "$scripts/search-target.sh" --toggle "$test_dir/search-snapshot.json")
[[ $toggle == 'change-prompt(作業を検索> )+reload(bash '*' --list '*' default)' ]]

search_handler
preview=$(READ_STATUS=1 bash "$scripts/search-target.sh" --preview "$test_dir/search-snapshot.json" w2:p1)
[[ "$preview" == *'端末出力を取得できませんでした'* ]]
expect_no_notification 'search: preview failure stays in preview'

for status in 1 130; do
  search_handler
  FZF_STATUS=$status run_search
  expect_calls "search: cancel $status" <<<'api snapshot'
  expect_no_notification "search: cancel $status"
done

search_handler
if FZF_STATUS=2 run_search; then exit 1; fi
expect_calls 'search: fzf failure' <<<'api snapshot'
expect_notified 'search: fzf failure' '作業検索に失敗しました'

search_handler
if FOCUS_STATUS=1 FZF_PICK="'codex" run_search; then exit 1; fi
expect_notified 'search: target closed' '選択したペインへ移動できませんでした'

# 改行や TAB を含むタイトルも 1 候補に収め、制御文字を端末へ渡さない。
jq '.result.snapshot.panes[1].terminal_title_stripped = "制御\n文字\t入り\u001bタイトル"' \
  "$test_dir/search-snapshot.json" >"$test_dir/search-control.json"
mv "$test_dir/search-control.json" "$test_dir/search-snapshot.json"
search_handler
FZF_PICK="'制御" run_search
(($(wc -l <"$test_dir/search-targets.tsv") == 5))
awk -F '\t' 'NF != 7 {exit 1}' "$test_dir/search-targets.tsv"

printf '%s\n' '{"result":{"snapshot":{"workspaces":[],"tabs":[],"agents":[],"panes":[]}}}' \
  >"$test_dir/search-snapshot.json"
search_handler
run_search
expect_calls 'search: empty session' <<<'api snapshot'
expect_notified 'search: empty session' '検索できるペインがありません'

for invalid in '{}' '{"result":{"snapshot":{"workspaces":null,"tabs":[],"agents":[],"panes":[]}}}' broken; do
  printf '%s\n' "$invalid" >"$test_dir/search-snapshot.json"
  search_handler
  if run_search 2>/dev/null; then exit 1; fi
  expect_calls 'search: invalid snapshot' <<<'api snapshot'
  expect_notified 'search: invalid snapshot' 'ペイン一覧を作成できませんでした'
done

start_case <<'EOF'
respond() { return 1; }
EOF
if run_search; then exit 1; fi
expect_calls 'search: snapshot failure' <<<'api snapshot'
expect_notified 'search: snapshot failure' 'ペイン一覧の取得に失敗しました'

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

prompt_handler null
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
agent_command_handler null
run_agent_command quit
expect_calls 'agent command: not agent' <<<'pane get p1'
expect_notified 'agent command: not agent' 'エージェントのペインではありません'

# --- Rex (REX_ORIGIN_BLOCK) ---

cat >"$test_dir/bin/rex" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
jq -cn --args '$ARGS.positional' -- "$@" >>"$TEST_DIR/rex-calls.jsonl"
case "$1 $2 ${3:-}" in
"block call process") printf '%s\n' "$REX_TEST_PROCESS" ;;
"block call program_status") [[ -n "$REX_TEST_STATUS" ]] && printf '%s\n' "$REX_TEST_STATUS" ;;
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

printf 'herdr script tests passed\n'

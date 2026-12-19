#!/usr/bin/env bash
# shellcheck disable=SC2016
set -eEuo pipefail
trap 'printf "line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

repo_root=$(git rev-parse --show-toplevel)
dc_tabs="$repo_root/pkgs/dc-tabs/dc-tabs"
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
mkdir -p "$test_dir/bin" "$test_dir/work" "$test_dir/tmp"
export TEST_DIR="$test_dir" TMPDIR="$test_dir/tmp"
export HERDR_ENV=1 HERDR_WORKSPACE_ID=w1

cat >"$test_dir/bin/herdr" <<'EOF'
#!/usr/bin/env bash
printf 'herdr %s\n' "$*" >>"$TEST_DIR/calls"
case "$1 $2" in
"tab create") echo '{"result":{"tab":{"tab_id":"t9"},"root_pane":{"pane_id":"p9"}}}' ;;
"pane run")
  [[ -z ${PANE_RUN_FAILS:-} ]] || exit 1
  file=${4#dc-tabs --open }
  cat -- "$file" >>"$TEST_DIR/opened"
  rm -- "$file"
  ;;
esac
EOF
cat >"$test_dir/bin/devcontainer" <<'EOF'
#!/usr/bin/env bash
[[ $1 == exec && $2 == --workspace-folder && $3 == . ]] || exit 9
shift 3
case "${3:-}" in
*'head -c'*)
  case "${READ:-}" in
  flood)
    head -c 50000000 /dev/zero | tr '\0' x
    exit 0
    ;;
  hang) exec sleep 20 ;;
  esac
  ;;
*'"$1.tmp"'*) echo "$5" >>"$TEST_DIR/failed-writes" ;;
esac
exec "$@"
EOF
real_timeout=$(command -v timeout)
# Shorten only the call a case makes hang (HANG names part of its command), so that a slow
# machine cannot cut another call short.
cat >"$test_dir/bin/timeout" <<EOF
#!/usr/bin/env bash
[[ \$1 == -k ]] || exit 9
[[ -n \${HANG:-} && "\$*" == *"\$HANG"* ]] || exec "$real_timeout" "\$@"
shift 3
exec "$real_timeout" -k 1 2 "\$@"
EOF
chmod +x "$test_dir/bin/"*
export PATH="$test_dir/bin:$PATH"
cd "$test_dir/work"

export id=11111111-2222-3333-4444-555555555555
export next=22222222-2222-3333-4444-555555555555
export request='{"agent":"claude","label":"a","args":["x y"]}'

run() {
  local want=$1 got=0
  rm -rf -- requests "$test_dir/failed"
  : >"$test_dir/calls"
  : >"$test_dir/opened"
  : >"$test_dir/failed-writes"
  "$real_timeout" 30 "$dc_tabs" requests bash -c "$2" || got=$?
  if ((got != want)); then
    printf 'dc-tabs: exit %s, want %s: %s\n' "$got" "$want" "$2" >&2
    exit 1
  fi
  [[ -z $(ls -A "$TMPDIR") ]]
}
put='printf "%s\n" "$request" >"$DC_TABS_DIR/r" && mv "$DC_TABS_DIR/r" "$DC_TABS_DIR/$id.json"; '
wait_failed='for _ in {1..100}; do [[ ! -e $DC_TABS_DIR/$id.failed ]] || break; sleep 0.1; done
  cat "$DC_TABS_DIR/$id.failed" >"$TEST_DIR/failed"; rm -f "$DC_TABS_DIR/$id".*; '

run 7 "$put exit 7"
[[ $(<"$test_dir/opened") == "$request" ]]
[[ -z $(ls -A requests) ]]

PANE_RUN_FAILS=1 run 0 "$put"
grep -Fxq 'herdr tab close t9' "$test_dir/calls"
[[ ! -s $test_dir/failed-writes ]]

PANE_RUN_FAILS=1 run 0 "$put $wait_failed"
grep -Fxq 'herdr tab close t9' "$test_dir/calls"
[[ -s $test_dir/failed ]]

HANG="/$id.json" run 0 'mkfifo "$DC_TABS_DIR/$id.json"; '"$wait_failed"'id=$next; '"$put"
grep -Fxq '依頼を読み取れません' "$test_dir/failed"
[[ $(<"$test_dir/opened") == "$request" ]]

HANG='"$1.tmp"' run 0 'mkfifo "$DC_TABS_DIR/$id.failed.tmp"; echo x >"$DC_TABS_DIR/$id.json"
  for _ in {1..100}; do [[ ! -s $TEST_DIR/failed-writes ]] || break; sleep 0.1; done; id=$next; '"$put"
[[ $(wc -l <"$test_dir/failed-writes") -eq 1 ]]
[[ $(<"$test_dir/opened") == "$request" ]]

run 0 'printf "%-1048575s\n" "$request" >"$DC_TABS_DIR/r"; mv "$DC_TABS_DIR/r" "$DC_TABS_DIR/$id.json"'
[[ $(jq -c . "$test_dir/opened") == "$request" ]]
for tail in '\n' '\0'; do
  run 0 'printf "%-1048576s'"$tail"'" "$request" >"$DC_TABS_DIR/r"; mv "$DC_TABS_DIR/r" "$DC_TABS_DIR/$id.json"; '"$wait_failed"
  grep -Fq '依頼が大きすぎます' "$test_dir/failed"
done

READ=flood run 0 "$put $wait_failed"
grep -Fq '依頼が大きすぎます' "$test_dir/failed"
HANG='head -c' READ=hang run 0 "$put $wait_failed"
grep -Fxq '依頼を読み取れません' "$test_dir/failed"

run 0 'for n in {1..9}; do
    id=0000000$n-2222-3333-4444-555555555555
    request="{\"agent\":\"claude\",\"label\":\"$n\",\"args\":[]}"
    ((n > 1)) || request=x
    '"$put"'
  done; '"$wait_failed"
grep -Fq '依頼が多すぎます' "$test_dir/failed"
[[ $(jq -r .label "$test_dir/opened" | tr '\n' ' ') == '2 3 4 5 6 7 8 ' ]]

echo "dc-tabs: ok"

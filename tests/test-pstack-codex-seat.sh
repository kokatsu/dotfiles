#!/usr/bin/env bash
set -euo pipefail

repo_root=$(git rev-parse --show-toplevel)
seat="$repo_root/bin/pstack-codex-seat"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
export TMPDIR="$work" FAKE_DIR="$work"

# Fake codex: records its arguments and stdin, then behaves as FAKE_MODE says.
cat >"$work/bin/codex" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$FAKE_DIR/argv"
cat >"$FAKE_DIR/stdin"
while [[ $# -gt 0 ]]; do
  [[ $1 != -o ]] || out=$2
  shift
done
case $FAKE_MODE in
ok) printf 'F1 finding\n' >"$out" ;;
empty) : >"$out" ;;
fail)
  echo 'model unavailable' >&2
  exit 3
  ;;
esac
FAKE
chmod +x "$work/bin/codex"
export PATH="$work/bin:$PATH"

FAKE_MODE=ok "$seat" /repo <<<'review this' >"$work/out"
[[ $(<"$work/out") == 'F1 finding' ]]
[[ $(<"$work/stdin") == 'review this' ]]
[[ $(tr '\n' ' ' <"$work/argv") == "exec -s read-only -C /repo -o $work/pstack-codex-seat."*"/result.md - " ]]

rc=0
FAKE_MODE=fail "$seat" /repo <<<'review this' >"$work/out" 2>"$work/err" || rc=$?
[[ $rc == 3 && ! -s $work/out ]]
grep -qF 'vacant (codex exited 3' "$work/err"
grep -qF 'model unavailable' "$work/err"

# Exit 0 without a report is still a vacancy, never "no findings".
rc=0
FAKE_MODE=empty "$seat" /repo <<<'review this' >"$work/out" 2>"$work/err" || rc=$?
[[ $rc == 1 && ! -s $work/out ]]
grep -qF 'vacant (codex exited 0' "$work/err"

rc=0
FAKE_MODE=ok "$seat" /repo </dev/null 2>/dev/null || rc=$?
[[ $rc == 64 ]]
rc=0
FAKE_MODE=ok "$seat" </dev/null 2>/dev/null || rc=$?
[[ $rc == 64 ]]

echo 'PASS: pstack-codex-seat'

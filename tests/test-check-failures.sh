#!/usr/bin/env bash
set -eEuo pipefail
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"
trap 'report_failure "$LINENO"' ERR
repo_root=$(git rev-parse --show-toplevel)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
cat >"$test_dir/selene" <<'MOCK'
#!/usr/bin/env bash
[[ $PWD != */nvim ]] || exit 23
MOCK
cat >"$test_dir/deno" <<'MOCK'
#!/usr/bin/env bash
if [[ -n ${TYPE_CHECK_TRACE:-} ]]; then
  echo deno >>"$TYPE_CHECK_TRACE"
  exit 0
fi
if [[ "$PWD $*" == *"$DENO_FAIL_TARGET"* ]]; then
  exit 23
fi
MOCK
for tool in nix tsc; do
  cat >"$test_dir/$tool" <<'MOCK'
#!/usr/bin/env bash
tool=${0##*/}
echo "$tool" >>"$TYPE_CHECK_TRACE"
[[ $tool != "$FAIL_TOOL" ]] || exit 23
case "$tool" in
nix) printf '%s\n' /nix/store/mock-node-types ;;
tsc) [[ "$*" == '-p tsconfig.json --typeRoots /nix/store/mock-node-types/node_modules/@types' ]] ;;
esac
MOCK
  chmod +x "$test_dir/$tool"
done
cat >"$test_dir/typos" <<'MOCK'
#!/usr/bin/env bash
exit 23
MOCK
cat >"$test_dir/gofmt" <<'MOCK'
#!/usr/bin/env bash
case "$GOFMT_TEST_MODE" in
error) echo 'gofmt failed' >&2; exit 23 ;;
diff) echo 'tools/example.go' ;;
clean) touch "$0.clean" ;;
esac
MOCK
chmod +x "$test_dir/selene" "$test_dir/deno" "$test_dir/typos" "$test_dir/gofmt"
cd "$repo_root"
export PATH="$test_dir:$PATH"
for mode in error diff; do
  if GOFMT_TEST_MODE=$mode just go-fmt-check >"$test_dir/output" 2>&1; then unexpected_success "$LINENO"; fi
done
export DENO_FAIL_TARGET=zeno/config.ts
for recipe in lua-lint deno-lint deno-fmt-check deno-check; do
  if just "$recipe" >"$test_dir/output" 2>&1; then
    echo "Expected failure from $recipe" >&2
    exit 1
  fi
done
# Nix must supply the types before tsc runs. Deno must run after either Node failure.
trace="$test_dir/type-check.trace"
TYPE_CHECK_TRACE="$trace" FAIL_TOOL='' just type-check >"$test_dir/output" 2>&1
printf '%s\n' nix tsc deno | diff - "$trace"
for tool in nix tsc; do
  trace="$test_dir/$tool.trace"
  if TYPE_CHECK_TRACE="$trace" FAIL_TOOL="$tool" just type-check >"$test_dir/output" 2>&1; then
    unexpected_success "$LINENO"
  fi
  expected=(nix)
  if [[ $tool == tsc ]]; then expected+=(tsc); fi
  expected+=(deno)
  printf '%s\n' "${expected[@]}" | diff - "$trace"
  grep -Fxq 'failed: node-check' "$test_dir/output"
done
# A failed recipe must not stop the ones after it, and only it is reported.
if GOFMT_TEST_MODE=clean just _run-all "typos go-fmt-check" >"$test_dir/output" 2>&1; then unexpected_success "$LINENO"; fi
if ! grep -Fqx 'failed: typos' "$test_dir/output" || [[ ! -f "$test_dir/gofmt.clean" ]]; then
  cat "$test_dir/output" >&2
  printf '%s:%s: unexpected _run-all output\n' "${BASH_SOURCE[0]##*/}" "$LINENO" >&2
  exit 1
fi
printf 'Check failure propagation tests passed\n'

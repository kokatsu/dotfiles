# shellcheck shell=bash
# Helpers shared by the tests/test-*.sh suites. Source it; do not run it.
# BASH_SOURCE[1] is the test that called the helper, so failures name that file.

# Use as: trap 'report_failure "$LINENO"' ERR
report_failure() {
  local rc=$? line=$1
  printf '%s:%s: exit %s: %s\n' "${BASH_SOURCE[1]##*/}" "$line" "$rc" "$BASH_COMMAND" >&2
}

unexpected_success() {
  printf '%s:%s: expected a failure, but the command succeeded\n' "${BASH_SOURCE[1]##*/}" "$1" >&2
  exit 1
}

# The caller initializes failures=0 and exits non-zero when it is positive.
pass() { echo "  PASS $1"; }
fail() {
  echo "  FAIL $1" >&2
  failures=$((failures + 1))
}

expect_eq() {
  [[ $3 == "$2" ]] && return
  printf '%s:%s: %s\n--- expected\n%s\n--- actual\n%s\n' \
    "${BASH_SOURCE[1]##*/}" "${BASH_LINENO[0]}" "$1" "$2" "$3" >&2
  exit 1
}

finish() {
  if ((failures > 0)); then
    echo "$1 tests: $failures failure(s)" >&2
    exit 1
  fi
  echo "$1 tests passed"
}

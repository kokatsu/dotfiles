#!/usr/bin/env bash
set -euo pipefail

# flake-outdated が git ls-remote の失敗をその行に示して残りのインプットを確かめ続け、
# 最後に非ゼロで終わることを、偽の git で確かめる。

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

failures=0
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"

mkdir -p "$test_dir/bin"
export PATH="$test_dir/bin:$PATH"
cat >"$test_dir/bin/git" <<'MOCK'
#!/usr/bin/env bash
[[ $1 == ls-remote ]] || exit 1
[[ ${GIT_TERMINAL_PROMPT:-} == 0 ]] || exit 99
case $2 in
*/gone) exit 128 ;;
*/same) printf '%s\tHEAD\n' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa ;;
*/moved) printf '%s\trefs/heads/main\n' cccccccccccccccccccccccccccccccccccccccc ;;
esac
MOCK
chmod +x "$test_dir/bin/git"

cat >"$test_dir/flake.lock" <<'LOCK'
{
  "root": "root",
  "nodes": {
    "root": { "inputs": { "a-same": "a", "b-gone": "b", "c-moved": "c" } },
    "a": {
      "original": { "type": "github", "owner": "o", "repo": "same" },
      "locked": { "rev": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" }
    },
    "b": {
      "original": { "type": "github", "owner": "o", "repo": "gone" },
      "locked": { "rev": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" }
    },
    "c": {
      "original": { "type": "github", "owner": "o", "repo": "moved", "ref": "main" },
      "locked": { "rev": "dddddddddddddddddddddddddddddddddddddddd" }
    }
  }
}
LOCK

rc=0
out=$("$repo_root/pkgs/flake-outdated/flake-outdated" "$test_dir/flake.lock" 2>&1) || rc=$?
check() {
  if grep -Eq "$2" <<<"$out"; then pass "$1"; else fail "$1: $out"; fi
}
check 'unchanged input is ok' '^a-same .* -> ok$'
check 'failed fetch is reported on its line' '^b-gone .* -> ERROR'
check 'later inputs are still checked' '^c-moved .* -> NEW ccccccc'
if ((rc != 0)); then pass 'a failed fetch makes the run fail'; else fail 'exit 0 despite a failed fetch'; fi

exit $((failures > 0))

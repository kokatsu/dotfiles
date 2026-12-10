#!/usr/bin/env bash
set -euo pipefail

# bin/wsl-open が URL を cmd.exe の構文解析に通さず、DLL 指定と別の 1 引数のまま
# rundll32.exe へ渡すことを確かめる。Windows 側の実行ファイルはすべて偽物に差し替える。

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

failures=0
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"

mkdir -p "$test_dir/bin"
export TEST_LOG="$test_dir/log"
export PATH="$test_dir/bin:$PATH"
for exe in rundll32.exe cmd.exe explorer.exe; do
  cat >"$test_dir/bin/$exe" <<'MOCK'
#!/usr/bin/env bash
{
  printf '%s %s\n' "${0##*/}" "$#"
  printf '%s\n' "$@"
} >>"$TEST_LOG"
exit "${TEST_RC:-0}"
MOCK
  chmod +x "$test_dir/bin/$exe"
done

for url in \
  'https://example.com/?a=1&b=2' \
  'https://example.com/a|calc' \
  'https://example.com/>%TEMP%\f' \
  'https://example.com/a^b' \
  'https://example.com/a b&c'; do
  : >"$TEST_LOG"
  if "$repo_root/bin/wsl-open" "$url" &&
    [[ $(<"$TEST_LOG") == "rundll32.exe 2"$'\n'"url.dll,FileProtocolHandler"$'\n'"$url" ]]; then
    pass "$url"
  else
    fail "$url: $(<"$TEST_LOG")"
  fi
done

rc=0
TEST_RC=1 "$repo_root/bin/wsl-open" https://example.com/ || rc=$?
if [[ $rc == 1 ]]; then
  pass 'rundll32.exe exit 1 propagates'
else
  fail "rundll32.exe exit 1: got $rc"
fi

if "$repo_root/bin/wsl-open"; then
  fail 'no argument: succeeded'
else
  pass 'no argument fails'
fi

exit $((failures > 0))

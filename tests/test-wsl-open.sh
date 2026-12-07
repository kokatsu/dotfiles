#!/usr/bin/env bash
set -euo pipefail

# bin/wsl-open が URL を cmd.exe の構文解析に通さず、1 つの引数のまま
# explorer.exe へ渡すことを、偽の explorer.exe と cmd.exe で確かめる。

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

failures=0
# shellcheck source=tests/test-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/test-lib.sh"

mkdir -p "$test_dir/bin"
export TEST_LOG="$test_dir/log"
export PATH="$test_dir/bin:$PATH"
for exe in explorer.exe cmd.exe; do
  cat >"$test_dir/bin/$exe" <<'MOCK'
#!/usr/bin/env bash
{
  printf '%s %s\n' "${0##*/}" "$#"
  printf '%s\n' "$@"
} >>"$TEST_LOG"
exit "${TEST_RC:-1}"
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
  if "$repo_root/bin/wsl-open" "$url" && [[ $(<"$TEST_LOG") == "explorer.exe 1"$'\n'"$url" ]]; then
    pass "$url"
  else
    fail "$url: $(<"$TEST_LOG")"
  fi
done

if TEST_RC=2 "$repo_root/bin/wsl-open" https://example.com/; then
  fail 'explorer.exe exit 2: succeeded'
else
  pass 'explorer.exe exit 2 fails'
fi

if "$repo_root/bin/wsl-open"; then
  fail 'no argument: succeeded'
else
  pass 'no argument fails'
fi

exit $((failures > 0))

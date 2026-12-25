#!/usr/bin/env bash
set -euo pipefail

# wsl-open が URL とファイル名をシェルの構文解析に通さず、DLL 指定と別の 1 引数のまま
# rundll32.exe へ渡すことと、WSL 用に生成した LazyGit の open と openLink が 1 引数のまま
# wsl-open へ渡すことを確かめる。Windows 側の実行ファイルはすべて偽物に差し替える。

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
  if "$repo_root/pkgs/wsl-open/wsl-open" "$url" &&
    [[ $(<"$TEST_LOG") == "rundll32.exe 2"$'\n'"url.dll,FileProtocolHandler"$'\n'"$url" ]]; then
    pass "$url"
  else
    fail "$url: $(<"$TEST_LOG")"
  fi
done

# wslpath は WSL にしかない
cat >"$test_dir/bin/wslpath" <<'MOCK'
#!/usr/bin/env bash
[[ $# == 3 && $1 == -w && $2 == -- && $3 != unmapped ]] && printf 'C:\%s\n' "$3"
MOCK
chmod +x "$test_dir/bin/wslpath"
cd "$test_dir"
mkdir 'a dir'
# shellcheck disable=SC2016 # 展開されずに届くことを確かめる
files=('a dir' 'a b&c,d.html' '☃$(id)%PATH%.html' -x.html)
touch -- "${files[@]:1}"
for file in "${files[@]}"; do
  : >"$TEST_LOG"
  if "$repo_root/pkgs/wsl-open/wsl-open" "$file" &&
    [[ $(<"$TEST_LOG") == "rundll32.exe 2"$'\n'"shell32.dll,ShellExec_RunDLL"$'\n'"C:\\$file" ]]; then
    pass "file: $file"
  else
    fail "file: $file: $(<"$TEST_LOG")"
  fi
done

: >"$TEST_LOG"
rc=0
TEST_RC=1 "$repo_root/pkgs/wsl-open/wsl-open" 'a dir' https://example.com/ || rc=$?
if [[ $rc == 1 && $(grep -c '^rundll32.exe' "$TEST_LOG") == 2 ]]; then
  pass 'opens the rest after a failure and reports it'
else
  fail "several arguments: exit $rc: $(<"$TEST_LOG")"
fi

touch unmapped
: >"$TEST_LOG"
rc=0
"$repo_root/pkgs/wsl-open/wsl-open" unmapped 'a dir' || rc=$?
if [[ $rc == 1 && $(grep -c '^rundll32.exe' "$TEST_LOG") == 1 ]]; then
  pass 'opens the rest after wslpath fails and reports it'
else
  fail "wslpath failure: exit $rc: $(<"$TEST_LOG")"
fi

rc=0
TEST_RC=1 "$repo_root/pkgs/wsl-open/wsl-open" https://example.com/ || rc=$?
if [[ $rc == 1 ]]; then
  pass 'rundll32.exe exit 1 propagates'
else
  fail "rundll32.exe exit 1: got $rc"
fi

if "$repo_root/pkgs/wsl-open/wsl-open"; then
  fail 'no argument: succeeded'
else
  pass 'no argument fails'
fi

# LazyGit は {{filename}} と {{link}} を二重引用符で囲み \ " $ ` をエスケープしてから $SHELL -c に渡す
# (pkg/commands/oscommands/cmd_obj_builder.go の Quote)
lazygit_os=$(nix eval --json --no-update-lock-file \
  "$repo_root#homes.ci-wsl.config.programs.lazygit.settings.os")
cat >"$test_dir/bin/wsl-open" <<'MOCK'
#!/usr/bin/env bash
{
  printf '%s %s\n' "${0##*/}" "$#"
  printf '%s\n' "$@"
} >>"$TEST_LOG"
MOCK
chmod +x "$test_dir/bin/wsl-open"
# PATH を偽物だけにして、設定が別のコマンドに変わっても本物を起動させない
ln -s "$BASH" "$test_dir/bin/bash"
for key in open openLink; do
  command=$(jq -r ".$key" <<<"$lazygit_os")
  # shellcheck disable=SC2016 # 展開されずに届くことを確かめる
  for value in 'https://example.com/?a=1&b=2' '/tmp/$HOME`id`"x\y;z'; do
    quoted=${value//\\/\\\\}
    quoted=${quoted//\"/\\\"}
    quoted=${quoted//\$/\\\$}
    quoted=${quoted//\`/\\\`}
    : >"$TEST_LOG"
    if PATH=$test_dir/bin bash -c "${command%%'{{'*}\"$quoted\"${command#*'}}'}" &&
      [[ $(<"$TEST_LOG") == "wsl-open 1"$'\n'"$value" ]]; then
      pass "LazyGit $key: $value"
    else
      fail "LazyGit $key $value: $command: $(<"$TEST_LOG")"
    fi
  done
done

exit $((failures > 0))

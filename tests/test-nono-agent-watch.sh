#!/usr/bin/env bash
set -eEuo pipefail
trap 'printf "line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

# nono-agent-watch.pl が監視の準備を確かめてからコマンドを起動し、確認のたびに ok を、
# 外れたマウントのパスを fd 8 に書くことを、用意した mountinfo で確かめる。

repo_root=$(git rev-parse --show-toplevel)
watch=$repo_root/modules/home/programs/nono/nono-agent-watch.pl
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
cd "$test_dir"
export NONO_AGENT_MOUNTINFO=$test_dir/mountinfo NONO_AGENT_WATCH_TIMEOUT=1

mountinfo() {
  printf '36 25 0:32 / /p %s - ext4 /dev/sda rw\n' "$1" >mountinfo
}

run() {
  local want=$1 got=0
  shift
  : >alerts
  rm -f started
  perl "$watch" /p -- "$@" 8>alerts 2>err || got=$?
  if ((got != want)); then
    printf 'watch %s: exit %s, want %s\n' "$*" "$got" "$want" >&2
    cat err >&2
    exit 1
  fi
}

# mountinfo を開けなければ起動しない
rm -f mountinfo
run 1 touch started
[[ ! -e started ]]

# 最初の確認で外れていたら起動せず、パスを知らせる
mountinfo rw,relatime
run 1 touch started
[[ ! -e started ]]
grep -Fxq /p alerts

# 準備が時間内に終わらなければ起動しない (書き手のいない FIFO は open で止まる)
mkfifo mountinfo.fifo
NONO_AGENT_MOUNTINFO=$test_dir/mountinfo.fifo run 1 touch started
[[ ! -e started ]]

# 確認のたびに ok を書き、外れたらパスを書く。終了コードはコマンドのものを返す
mountinfo ro,relatime
# 監視は開いた mountinfo を読み直すので、置き換えずに同じファイルへ書く
export -f mountinfo
run 3 bash -c 'touch started; sleep 1.5; mountinfo rw,relatime; sleep 1.5; exit 3'
[[ -e started ]]
grep -Fxq ok alerts
grep -Fxq /p alerts
[[ $(grep -Fxn /p alerts | cut -d: -f1) -gt $(grep -Fxn ok alerts | head -1 | cut -d: -f1) ]]

echo "nono-agent-watch: ok"

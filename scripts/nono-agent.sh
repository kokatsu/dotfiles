# shellcheck shell=bash
# nono-agent: Claude Code / Codex / Pi を nono の中で起動する。
#
# Usage:
#   nono-agent [nono run のオプション...] <claude|codex|pi> [args...]
#
# Landlock は pathname Unix socket への connect を止めず、WSL2 では nono の
# af_unix_mediation も使えない。systemd・docker・herdr・WSL interop の socket から
# サンドボックスの外でプロセスを起動できてしまうため、外側の bwrap で隠す。

usage() {
  echo "Usage: nono-agent [nono run options...] <claude|codex|pi> [args...]" >&2
  exit 2
}

nono_args=()
while (($# > 0)) && [[ $1 != claude && $1 != codex && $1 != pi ]]; do
  nono_args+=("$1")
  shift
done
(($# > 0)) || usage
agent=$1
shift
resume_prefix=(nono-agent "${nono_args[@]}" "$agent")

cwd=$(pwd -P)
home=$(realpath -- "$HOME")

for file in "$home"/.config/git/config.*; do
  [[ ! -f $file ]] || nono_args+=(--read-file "$file")
done
case $home/ in
"${cwd%/}"/*)
  echo "nono-agent: $cwd はホームディレクトリ全体を書き込み可能にするため起動しません" >&2
  exit 1
  ;;
esac
case $cwd/ in
/tmp/* | /private/* | /run/* | /mnt/* | "$home"/.config/* | "$home"/.local/* | "$home"/.cache/*)
  echo "nono-agent: $cwd からは起動できません" >&2
  exit 1
  ;;
esac

# .git が無いと中で作った .git を外の git が読む。worktree の .git はファイルで、実体が外にある
if [[ ! -d .git || -L .git ]]; then
  echo "nono-agent: git リポジトリのルートで起動してください (worktree は不可)" >&2
  exit 1
fi

if [[ -e .git/commondir && $(<.git/commondir) != ./ ]]; then
  echo "nono-agent: .git/commondir があるため保護できません" >&2
  exit 1
fi
hooks=$(realpath -m -- "$(git rev-parse --git-path hooks)")
# ルート自身を読み取り専用にすると作業できない
if [[ $hooks == "$cwd" ]]; then
  echo "nono-agent: core.hooksPath ($hooks) を保護できません" >&2
  exit 1
fi
# macOS の Seatbelt 規則は固定で、リポジトリごとの core.hooksPath を守れない
if [[ $(uname) == Darwin && $hooks == "$cwd"/* && $hooks != "$cwd/.git/hooks" ]]; then
  echo "nono-agent: core.hooksPath ($hooks) を保護できません" >&2
  exit 1
fi

data=$home/.local/share/nono-agent
mkdir -p "$data/claude/tmp" "$data/codex/tmp" "$data/pi/tmp"
session_ref=$data/$agent/tmp/session.$$

# Claude Code と Codex は再開しても model と effort を戻さないため、最後の対話リクエストの値を
# 再開のフラグにして出す。対話のリクエストが無ければ何も出さない
session_flags() {
  case $agent in
  claude)
    jq -rn 'last(inputs | select(.type == "api-request" and .querySource == "repl_main_thread"))
      | .params | ("--model", .model), (.output_config.effort // empty | "--effort", .)' "$1"
    ;;
  codex)
    jq -rn 'last(inputs | select(.type == "turn_context")) | .payload
      | ("-m", .model), (.effort // empty | "-c", "model_reasoning_effort=\(.)")' "$1"
    ;;
  esac
}

# 補うフラグは再開する ID の直後に置く。末尾だと `--` の後ろに入り、引数として扱われる
# `--` より後ろはプロンプトなので、オプションとして読まない
resumed='' resume_at=0 interactive=1 options_end=$#
for ((i = 1; i <= $#; i++)); do
  if [[ ${!i} == -- ]]; then
    options_end=$((i - 1))
    break
  fi
done
case $agent in
claude)
  for ((i = 1; i <= options_end; i++)); do
    case ${!i} in
    --resume | -r) ((i == options_end)) || resume_at=$((i + 1)) ;;
    -p | --print) interactive='' ;;
    esac
  done
  ((resume_at == 0)) ||
    resumed=$(find "$data/claude/projects" -mindepth 2 -maxdepth 2 -name "${!resume_at}.jsonl" -print -quit 2>/dev/null) || true
  ;;
codex)
  if [[ ${1:-} == resume && -n ${2:-} ]]; then
    resume_at=2
    resumed=$(find "$data/codex/sessions" -name "rollout-*-$2.jsonl" -print -quit 2>/dev/null) || true
  fi
  ;;
esac
if [[ -n $resumed ]]; then
  mapfile -t resume_flags < <(session_flags "$resumed")
  for arg in "${@:1:options_end}"; do
    case $arg in
    -m | --model | --model=* | --effort | --effort=* | *model_reasoning_effort=*) resume_flags=() ;;
    esac
  done
  set -- "${@:1:resume_at}" "${resume_flags[@]}" "${@:resume_at+1}"
fi

case $agent in
claude)
  command=("$NONO_AGENT_CLAUDE" --plugin-dir "$data/claude/session-plugin" "$@")
  ;;
codex)
  command=("$NONO_AGENT_CODEX" -c 'sandbox_mode="danger-full-access"' -c 'approval_policy="on-request"')
  case ${1:-} in
  completion | doctor | e | exec | features | help | login | logout | mcp | plugin | review) interactive='' ;;
  *) command+=(--no-daemon) ;;
  esac
  command+=("$@")
  ;;
pi)
  command=("$NONO_AGENT_PI" "$@")
  ;;
esac

env_args=(
  CLAUDE_CONFIG_DIR="$data/claude"
  CLAUDE_CODE_TMPDIR="$data/claude/tmp"
  CODEX_HOME="$data/codex"
  PI_CODING_AGENT_DIR="$data/pi"
  TMPDIR="$data/$agent/tmp"
  TMPPREFIX="$data/$agent/tmp/zsh"
  NONO_AGENT_DATA="$data"
  NONO_AGENT_SESSION_REF="$session_ref"
)
if [[ $agent == pi ]]; then
  env_args+=(
    FFF_FRECENCY_DB="$data/pi/fff/frecency"
    FFF_HISTORY_DB="$data/pi/fff/history"
  )
fi
for name in "${!HERDR_@}" "${!CLAUDE_CODE_MESSAGING_@}" "${!CLAUDE_CODE_CHILD_@}" "${!CLAUDE_CODE_SESSION_@}" \
  CLAUDECODE WSL_INTEROP WSLENV DISPLAY WAYLAND_DISPLAY PULSE_SERVER DBUS_SESSION_BUS_ADDRESS SSH_AUTH_SOCK DOCKER_HOST; do
  env_args=(-u "$name" "${env_args[@]}")
done
# nono は本体を別の pty で動かすため、Herdr はペインの foreground プロセスから判定できない。
# HERDR_AGENT は外側のプロセスにだけ持たせる
nono_command=(
  env "${env_args[@]}" HERDR_AGENT="$agent"
  nono run --silent --allow-cwd --profile "nono-agent-$agent" "${nono_args[@]}" --
  env -u HERDR_AGENT "${command[@]}"
)
export HERDR_AGENT=$agent

# 外の git やフックマネージャが後で読むもののうち、まだ存在せず読み取り専用にできないもの
list_hook_configs() {
  find . .config -maxdepth 1 -regextype posix-extended \
    -regex '.*/hk(\.local)?\.pkl' 2>/dev/null | sed 's|^\./||' | sort -u || true
}
list_risky() {
  list_hook_configs
  find . -path ./.git -prune -o -mindepth 2 -name .git -print 2>/dev/null | sed 's|^\./||' | sort || true
}

# Claude Code と Codex が終了時に出す再開コマンドは nono-agent を通らない。
# ペインの幅で折り返すと拾えないので、model と effort は付けずに再開時に補う
# shellcheck disable=SC2329 # trap から呼ぶ
print_resume() {
  local transcript='' candidate
  # 過去の対話リクエストは今回が対話だったことを示さない。-p などの出力に混ぜない
  [[ -n $interactive && -t 1 && -s $session_ref ]] || return 0
  case $agent in
  claude) transcript=$(tail -n 1 -- "$session_ref") ;;
  codex)
    while IFS= read -r candidate; do
      # サブエージェントの source はオブジェクト
      if [[ -f $candidate ]] && head -n 1 -- "$candidate" | jq -e '.payload.source == "cli"' >/dev/null; then
        transcript=$candidate
        break
      fi
    done < <(tac -- "$session_ref")
    ;;
  esac
  [[ -f $transcript && -n $(session_flags "$transcript") ]] || return 0
  printf '\n再開:'
  case $agent in
  claude) printf ' %q' "${resume_prefix[@]}" --resume "$(basename -- "$transcript" .jsonl)" ;;
  codex) printf ' %q' "${resume_prefix[@]}" resume "$(head -n 1 -- "$transcript" | jq -r .payload.id)" ;;
  esac
  printf '\n'
}

locked=''
# shellcheck disable=SC2329 # trap から呼ぶ
cleanup() {
  if [[ -n $locked ]]; then
    local added
    added=$(comm -13 <(sort -u <<<"$risky_before") <(list_risky | sort -u))
    if [[ -n $added ]]; then
      printf 'nono-agent: セッション中に作られました。外で git やフックマネージャを使う前に確認してください:\n%s\n' "$added" >&2
    fi
    # マスクは外側で実体を消すと外れるため、最後のセッションだけが消す
    flock -x 10
    if flock -xn 9; then
      rm -f .git/commondir
      if [[ -f $created ]]; then
        while IFS= read -r path; do
          case $path in
          .claude | .codex | .pi) rmdir -- "$path" 2>/dev/null || true ;;
          esac
        done <"$created"
        rm -f -- "$created"
      fi
    fi
    flock -u 10
  fi
  if [[ -n ${HERDR_PANE_ID:-} ]]; then
    herdr pane report-metadata "$HERDR_PANE_ID" --source nono \
      --clear-display-agent >/dev/null || true
  fi
  print_resume || true
  rm -f -- "$session_ref"
}
trap cleanup EXIT

if [[ -n ${HERDR_PANE_ID:-} ]]; then
  herdr pane report-metadata "$HERDR_PANE_ID" --source nono \
    --display-agent $'\uf510'"  $agent" >/dev/null || true
fi

if [[ $(uname) == Darwin ]]; then
  status=0
  "${nono_command[@]}" || status=$?
  exit "$status"
fi

mounts=(
  --dev-bind / /
  --tmpfs /run
  --perms 0700 --dir "/run/user/$UID"
  --tmpfs /tmp
  --tmpfs /mnt
)
# bwrap は symlink 先のマウントポイントを作れない
if [[ -e /etc/resolv.conf ]]; then
  resolv=$(realpath -- /etc/resolv.conf)
  case $resolv in
  /run/* | /mnt/*) mounts+=(--ro-bind "$resolv" "$resolv") ;;
  esac
fi
if [[ -d $home/.config/herdr ]]; then
  mounts+=(--tmpfs "$home/.config/herdr")
  [[ ! -d $home/.config/herdr/hooks ]] ||
    mounts+=(--ro-bind "$home/.config/herdr/hooks" "$home/.config/herdr/hooks")
fi

# 後で隔離の外の git や Claude Code / Codex / Pi が実行するものを書き換えさせない。
# commondir があると git は config と hooks を別の場所から読むため、無害な値で先に作って固定する。
# "." だと libgit2 (Nix) がリポジトリを認識できない。
# 親を rename して差し替えられないよう、途中のディレクトリもマウントポイントにする
workspace_id=$(printf '%s' "$cwd" | sha256sum)
workspace_state="$data/workspaces/${workspace_id%% *}"
mkdir -p "$workspace_state"
created="$workspace_state/created"
# config の共有ロックでセッションを数え、別のロックで作成記録と後始末を直列化する。
exec 10>"$workspace_state/lock"
flock -x 10
exec 9<.git/config
flock -s 9
risky_before=$(list_risky)
locked=1
for path in .claude .codex .pi; do
  if [[ ! -e $path && ! -L $path ]]; then
    mkdir -- "$path"
    printf '%s\n' "$path" >>"$created"
  fi
done
mkdir -p .git/hooks .git/modules
[[ $hooks != "$cwd"/* ]] || mkdir -p "$hooks"
[[ -e .git/commondir ]] || echo ./ >.git/commondir
if [[ $(git config --bool extensions.worktreeConfig) == true ]]; then
  touch .git/config.worktree
fi
flock -u 10
protected=(.git/hooks .git/config .git/config.worktree .git/commondir .git/modules .claude .codex .pi)
[[ $hooks != "$cwd"/* ]] || protected+=("${hooks#"$cwd"/}")
mapfile -t hook_configs < <(list_hook_configs)
protected+=("${hook_configs[@]}")
if [[ $cwd == "$(realpath -- "$NONO_AGENT_DOTFILES")" ]]; then
  read -ra live <<<"$NONO_AGENT_LIVE_PATHS"
  protected+=("${live[@]}")
fi
declare -A bound=()
read_only=()
watched=()
for path in "${protected[@]}"; do
  [[ -e $path || -L $path ]] || continue
  partial=''
  IFS=/ read -ra parts <<<"$path"
  for part in "${parts[@]}"; do
    partial=${partial:+$partial/}$part
    if [[ -L $partial ]]; then
      echo "nono-agent: $partial が symlink のため保護できません" >&2
      exit 1
    fi
    if [[ $partial != "$path" && -z ${bound[$partial]:-} ]]; then
      bound[$partial]=1
      mounts+=(--bind "$cwd/$partial" "$cwd/$partial")
    fi
  done
  read_only+=(--ro-bind "$cwd/$path" "$cwd/$path")
  watched+=("$cwd/$path")
done
mounts+=("${read_only[@]}")

unit=nono-agent-$$.scope
timeout=${NONO_AGENT_WATCH_TIMEOUT:-10}
export NONO_AGENT_WATCH_TIMEOUT=$timeout
# 監視は確認が通るたびに ok を、外れたマウントのパスを書く。done は外側が systemd-run から戻ったときに書く
exec 8> >(
  stop_scope() {
    if systemctl --user kill --signal=KILL "$unit"; then
      printf '\r\nnono-agent: %sため、セッションを終了しました\r\n' "$1" >&2
    else
      printf '\r\nnono-agent: %sが、セッションを止められませんでした。%s を手動で止めてください\r\n' "$1" "$unit" >&2
    fi
  }
  while :; do
    if IFS= read -r -t "$timeout" line; then
      case $line in
      ok) continue ;;
      done) exit 0 ;;
      esac
      stop_scope "$line が外側で置き換えられ保護が外れた"
      printf '終了までに書き換えられた可能性があります。外で git などを使う前に中身を確認してください\r\n' >&2
    elif (($? > 128)); then
      stop_scope "マウント保護の監視から${timeout}秒間応答がなかった"
    else
      exit 0
    fi
    break
  done
  # 外側が done を書くときに SIGPIPE で止まらないよう、done まで読み続ける。
  # 止められなかった監視が fd 8 を持ち続けると EOF は来ない
  while IFS= read -r line && [[ $line != 'done' ]]; do :; done
)
watcher=$!
status=0
systemd-run --user --scope --quiet --collect --unit="$unit" --slice=claude.slice -p OOMPolicy=continue -- \
  bwrap "${mounts[@]}" --die-with-parent --chdir "$cwd" -- \
  perl "$NONO_AGENT_WATCH" "${watched[@]}" -- "${nono_command[@]}" 9<&- 10>&- || status=$?
echo 'done' >&8 2>/dev/null || true
exec 8>&-
wait "$watcher" || true
# 止まったままの監視プロセスは自分では終わらず、scope に残る
if systemctl --user is-active --quiet "$unit" && ! systemctl --user stop "$unit"; then
  printf 'nono-agent: 終了後に残った %s を止められませんでした。%s を手動で止めてください\r\n' "$unit" "$unit" >&2
fi
[[ ! -t 0 ]] || stty sane
exit "$status"

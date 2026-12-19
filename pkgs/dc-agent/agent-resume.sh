# shellcheck shell=bash
# nono-agent と dc-agent が共有する、Claude Code と Codex のセッションの再開。

claude_session_flags() {
  jq -rn 'last(inputs | select(.type == "api-request" and .querySource == "repl_main_thread"))
    | .params | ("--model", .model), (.output_config.effort // empty | "--effort", .)' "$1"
}

# fill_resume_args <agent> <Claude Code の設定ディレクトリ> [エージェントの引数...]
# interactive は対話で起動するなら空でない。
# 補うフラグは再開する ID の直後に置く。末尾だと `--` の後ろに入り、引数として扱われる
# shellcheck disable=SC2034 # resume_args は呼ぶ側が読む
fill_resume_args() {
  local claude_dir=$2 resume_at=0 transcript i
  resume_agent=$1
  shift 2
  resume_args=("$@")
  interactive=1
  # Codex は自分で model と effort を復元する。-m を補うと effort が既定値に戻る。
  if [[ $resume_agent == codex ]]; then
    while (($#)); do
      case $1 in
      -c | --config | --enable | --disable | --remote | --remote-auth-token-env | --env | -i | --image | -m | --model | \
        --local-provider | -p | --profile | -s | --sandbox | -C | --cd | --add-dir | -a | --ask-for-approval)
        (($# > 1)) || break
        shift
        ;;
      --) break ;;
      -*) ;;
      completion | doctor | e | exec | features | help | login | logout | mcp | plugin | review)
        interactive=''
        break
        ;;
      *) break ;;
      esac
      shift
    done
    return 0
  fi
  [[ $resume_agent == claude ]] || return 0

  # `--` より後ろはプロンプトなので、オプションとして読まない
  local explicit=''
  for ((i = 1; i <= $#; i++)); do
    case ${!i} in
    --) break ;;
    --resume | -r) ((i == $#)) || resume_at=$((i + 1)) ;;
    -p | --print) interactive='' ;;
    -m* | --model | --model=* | --effort | --effort=*) explicit=1 ;;
    esac
  done
  [[ -z $explicit && $resume_at -gt 0 && ${!resume_at} != -- ]] || return 0
  transcript=$(find "$claude_dir/projects" -mindepth 2 -maxdepth 2 -name "${!resume_at}.jsonl" -print -quit 2>/dev/null) || return 0
  [[ -n $transcript ]] || return 0
  local flags
  mapfile -t flags < <(claude_session_flags "$transcript")
  resume_args=("${@:1:resume_at}" "${flags[@]}" "${@:resume_at+1}")
}

# 対話の Codex に --no-daemon を足すかを返す。共有の app-server で動くと、フックに記録先が届かない。
# 接続先を自分で選んでいれば足さない。重ねて付けたり --remote と組み合わせたりすると Codex が拒む
needs_no_daemon() {
  local arg
  [[ $resume_agent == codex && -n $interactive ]] || return 1
  for arg in "$@"; do
    case $arg in
    --no-daemon | --remote | --remote=*) return 1 ;;
    --) break ;;
    esac
  done
}

# print_resume <セッションの記録> <再開コマンドの前置き...>
# 記録は SessionStart のたびに transcript のパスを足したもので、最後のものが今のセッション。
# Codex はサブエージェントや Claude Code から呼んだ Codex も記録し、その source は cli 以外になる。
# 過去の対話リクエストは今回が対話だったことを示さない。-p などの出力に混ぜない
# shellcheck disable=SC2329 # 終了時に呼ぶ
print_resume() {
  local ref=$1 transcript='' candidate
  shift
  [[ -n $interactive && -t 1 && -s $ref ]] || return 0
  case $resume_agent in
  claude)
    transcript=$(tail -n 1 -- "$ref")
    [[ -f $transcript && -n $(claude_session_flags "$transcript") ]] || return 0
    ;;
  codex)
    while IFS= read -r candidate; do
      if [[ -f $candidate ]] && head -n 1 -- "$candidate" | jq -e '.payload.source == "cli"' >/dev/null; then
        transcript=$candidate
        break
      fi
    done < <(tac -- "$ref")
    [[ -n $transcript ]] && jq -en 'any(inputs; .type == "turn_context")' "$transcript" >/dev/null || return 0
    ;;
  esac
  printf '\n再開:'
  case $resume_agent in
  claude) printf ' %q' "$@" --resume "$(basename -- "$transcript" .jsonl)" ;;
  codex) printf ' %q' "$@" resume "$(head -n 1 -- "$transcript" | jq -r .payload.id)" ;;
  esac
  printf '\n'
}

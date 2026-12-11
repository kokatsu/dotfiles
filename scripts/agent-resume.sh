# shellcheck shell=bash
# nono-agent と dc-agent が共有する、Claude Code と Codex のセッションの再開。
# どちらも再開しても model と effort を戻さず、終了時に出す再開コマンドはラッパーを通らない

# 最後の対話リクエストの model と effort を、再開のフラグにして出す。対話のリクエストが無ければ何も出さない
session_flags() {
  case $resume_agent in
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

# fill_resume_args <agent> <Claude Code の設定ディレクトリ> <CODEX_HOME> [エージェントの引数...]
# 引数を resume_args に入れ、再開するセッションの model と effort を補う。
# interactive は対話で起動するなら空でない。
# 補うフラグは再開する ID の直後に置く。末尾だと `--` の後ろに入り、引数として扱われる
# shellcheck disable=SC2034 # resume_args は呼ぶ側が読む
fill_resume_args() {
  local claude_dir=$2 codex_dir=$3 resume_at=0 options_end transcript='' arg i
  resume_agent=$1
  shift 3
  resume_args=("$@")
  interactive=1
  # `--` より後ろはプロンプトなので、オプションとして読まない
  options_end=$#
  for ((i = 1; i <= $#; i++)); do
    if [[ ${!i} == -- ]]; then
      options_end=$((i - 1))
      break
    fi
  done
  case $resume_agent in
  claude)
    for ((i = 1; i <= options_end; i++)); do
      case ${!i} in
      --resume | -r) ((i == options_end)) || resume_at=$((i + 1)) ;;
      -p | --print) interactive='' ;;
      esac
    done
    ((resume_at == 0)) ||
      transcript=$(find "$claude_dir/projects" -mindepth 2 -maxdepth 2 -name "${!resume_at}.jsonl" -print -quit 2>/dev/null) || true
    ;;
  codex)
    # サブコマンドと再開する ID の前にはオプションが付きうる。値を取るものは値も飛ばす
    local subcommand=''
    for ((i = 1; i <= options_end; i++)); do
      case ${!i} in
      -c | --config | --enable | --disable | --remote | --remote-auth-token-env | --env | -i | --image | -m | --model | \
        --local-provider | -p | --profile | -s | --sandbox | -C | --cd | --add-dir | -a | --ask-for-approval) ((++i)) ;;
      -*) ;;
      *)
        if [[ -n $subcommand ]]; then
          resume_at=$i
          break
        fi
        subcommand=${!i}
        case $subcommand in
        completion | doctor | e | exec | features | help | login | logout | mcp | plugin | review)
          interactive=''
          break
          ;;
        resume) ;;
        # サブコマンドではなくプロンプト
        *) break ;;
        esac
        ;;
      esac
    done
    ((resume_at == 0)) ||
      transcript=$(find "$codex_dir/sessions" -name "rollout-*-${!resume_at}.jsonl" -print -quit 2>/dev/null) || true
    ;;
  esac
  [[ -n $transcript ]] || return 0
  for arg in "${@:1:options_end}"; do
    case $arg in
    -m* | --model | --model=* | model=* | -cmodel=* | --config=model=* | --effort | --effort=* | *model_reasoning_effort=*) return 0 ;;
    esac
  done
  local flags
  mapfile -t flags < <(session_flags "$transcript")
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
  claude) transcript=$(tail -n 1 -- "$ref") ;;
  codex)
    while IFS= read -r candidate; do
      if [[ -f $candidate ]] && head -n 1 -- "$candidate" | jq -e '.payload.source == "cli"' >/dev/null; then
        transcript=$candidate
        break
      fi
    done < <(tac -- "$ref")
    ;;
  esac
  [[ -f $transcript && -n $(session_flags "$transcript") ]] || return 0
  printf '\n再開:'
  case $resume_agent in
  claude) printf ' %q' "$@" --resume "$(basename -- "$transcript" .jsonl)" ;;
  codex) printf ' %q' "$@" resume "$(head -n 1 -- "$transcript" | jq -r .payload.id)" ;;
  esac
  printf '\n'
}

#!/usr/bin/env bash
set -euo pipefail

# Codex が登録する `agent-guard codex` の入口を検証する。判定そのものは
# pkgs/agent-hooks/agent-guard の go test が、Claude Code 側の `banned` の入口は
# tests/test-banned-commands.sh が見る。
repo_root=$(git rev-parse --show-toplevel)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
guard="$work/agent-guard"
(cd "$repo_root/pkgs/agent-hooks/agent-guard" && go build -o "$guard" .)

guard_status() {
  local status
  set +e
  printf '%s' "$1" | "$guard" codex >/dev/null 2>&1
  status=$?
  set -e
  printf '%s' "$status"
}

bash_payload() {
  jq -cn --arg command "$1" '{tool_name: "Bash", tool_input: {command: $command}}'
}

expect_status() {
  local want=$1 label=$2 payload=$3 got
  got=$(guard_status "$payload")
  if [[ $got != "$want" ]]; then
    printf 'expected status %s (%s), got %s\n' "$want" "$label" "$got" >&2
    return 1
  fi
}

# go test は除外リストを直接渡すので、main.go がモードごとに渡す除外リストの
# 取り違えはここでしか見えない。codexSkipped が効いていれば両方とも期待どおりになる。
expect_status 2 'gh api repos/o/r' "$(bash_payload 'gh api repos/o/r')"
expect_status 0 'git push' "$(bash_payload 'git push')"

# go test は Herdr 入力の判定関数を見るだけで、codex の入口を通らない。
expect_status 2 'herdr agent prompt' "$(bash_payload 'herdr agent prompt w1:p1 test')"

# apply_patch は見出しのパスが /nix/store へ解決されるときだけ止める。相対パスは
# payload の cwd の下で解く。
ln -s /nix/store/zzzz-nonexistent "$work/storelink"
ln -s /nix/store "$work/storedir"
mkdir "$work/repo"
patch_payload() {
  jq -cn --arg patch "$1" --arg cwd "$2" '{tool_name: "apply_patch", cwd: $cwd, tool_input: {command: $patch}}'
}
expect_status 2 'apply_patch updating a store link' "$(patch_payload $'*** Begin Patch\n*** Update File: '"$work"$'/storelink\n@@\n-a\n+b\n*** End Patch' /)"
expect_status 2 'apply_patch with a relative store path' "$(patch_payload $'*** Begin Patch\n*** Add File: storedir/new.txt\n+x\n*** End Patch' "$work")"
expect_status 2 'apply_patch moving into the store' "$(patch_payload $'*** Begin Patch\n*** Update File: repo/a.txt\n*** Move to: storelink\n@@\n-a\n+b\n*** End Patch' "$work")"
expect_status 0 'apply_patch inside the repository' "$(patch_payload $'*** Begin Patch\n*** Add File: repo/new.txt\n+x\n*** End Patch' "$work")"
expect_status 2 'apply_patch without a patch' '{"tool_name":"apply_patch","tool_input":{}}'

# Bash と apply_patch 以外は素通しし、Bash なのにコマンドを読めない入力と
# tool_name のない入力は判定に届かないのでブロックする。
expect_status 0 'apply_patch without headers' '{"tool_name":"apply_patch","tool_input":{"command":"rm -rf build"}}'
expect_status 0 'other tool' '{"tool_name":"WebSearch","tool_input":{"command":"rm -rf build"}}'
expect_status 2 'Bash without command' '{"tool_name":"Bash","tool_input":{}}'
expect_status 2 'missing tool_name' '{"tool_input":{"command":"ls"}}'
expect_status 2 'malformed payload' '{'

# Home Manager が通常環境、nono-agent、devcontainer に配置する PreToolUse を評価する。
# nono-agent は通常環境の hooks.json を写しているが、配置先が別なので個別に取り出す。
# 生成されたコマンドのプロファイルのパスだけを上でビルドしたガードに差し替えて実行し、
# 配置される入口から判定までをつなげて確かめる。
hooks=$(nix eval --json --no-update-lock-file "$repo_root#homes" --apply '
    h: let
      pre = f: (builtins.fromJSON f.text).hooks.PreToolUse;
      c = h.ci.config;
    in {
      host = pre c.home.file.".config/codex/hooks.json";
      nono-agent = pre c.xdg.dataFile."nono-agent/codex/hooks.json";
      devcontainer = pre h.devcontainer.config.home.file.".config/codex/hooks.json";
      notice = {
        host = c.home.file.".config/codex/hooks.json".onChange;
        devcontainer = h.devcontainer.config.home.file.".config/codex/hooks.json".onChange;
      };
    }')

# 承認は CODEX_HOME ごとなので、nono-agent を配置する環境でだけ nono-agent での承認を案内する
jq -e '.notice | (.host | contains("nono-agent codex")) and (.devcontainer | contains("nono-agent") | not)' \
  <<<"$hooks" >/dev/null || {
    printf 'unexpected hooks.json change notices\n%s\n' "$(jq -r '.notice' <<<"$hooks")" >&2
    exit 1
  }

hook_status() {
  local status
  set +e
  printf '%s' "$2" | bash -c "$1" >/dev/null 2>&1
  status=$?
  set -e
  printf '%s' "$status"
}

expect_hook_status() {
  local want=$1 label=$2 command=$3 payload=$4 got
  got=$(hook_status "$command" "$payload")
  if [[ $got != "$want" ]]; then
    printf 'expected status %s (%s), got %s\n' "$want" "$label" "$got" >&2
    return 1
  fi
}

managed_patch=$(patch_payload $'*** Begin Patch\n*** Update File: '"$work"$'/storelink\n@@\n-a\n+b\n*** End Patch' /)
for env in host nono-agent devcontainer; do
  # 組ごとに 1 つのフックが、失敗時にツールを止める設定でガードを呼ぶ
  jq -e --arg env "$env" '.[$env] | map(.matcher) == ["^Bash$", "^apply_patch$"] and
    all(.[]; (.hooks | length) == 1 and .hooks[0].type == "command" and .hooks[0].onFailure == "block")' \
    <<<"$hooks" >/dev/null || {
      printf '%s: unexpected PreToolUse\n%s\n' "$env" "$(jq -c --arg env "$env" '.[$env]' <<<"$hooks")" >&2
      exit 1
    }
  jq -e --arg env "$env" '.[$env] | map(.hooks[0].command) | unique | length == 1' <<<"$hooks" >/dev/null
  command=$(jq -r --arg env "$env" '.[$env][0].hooks[0].command' <<<"$hooks")
  installed=$(sed -nE "s/.*exec '([^']+\/bin\/agent-guard)' codex\$/\1/p" <<<"$command")
  [[ -n $installed ]] || {
    printf '%s: the hook does not exec agent-guard codex\n%s\n' "$env" "$command" >&2
    exit 1
  }

  test_command=${command//"$installed"/$guard}
  expect_hook_status 0 "$env: Bash read" "$test_command" "$(bash_payload 'git status')"
  expect_hook_status 2 "$env: gh api without a method" "$test_command" "$(bash_payload 'gh api repos/o/r')"
  expect_hook_status 2 "$env: apply_patch to a managed path" "$test_command" "$managed_patch"
  # 未適用でガードが見つからなければ、素通しせずに止める
  expect_hook_status 2 "$env: guard not installed" "${command//"$installed"/$work/missing/agent-guard}" \
    "$(bash_payload 'git status')"
done

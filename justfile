lua_dirs := ".config/nvim .config/wezterm"
deno_files := ".config/zeno/config.ts scripts/fetch-deno-deps.ts tests/test-zeno.ts"

# List available recipes
default:
    @just --list

# Run all checks
check: (_run-all "check-static nix-eval")

# Run all checks except nix-eval (CI entry point; nix-eval is covered by `nix flake check`)
check-static: (_run-all "fmt-check lint typos " + test_recipes)

test_group_one := "banned-commands-test codex-guard-test codex-rules-test gh-api-guard-test agent-guard-cases-test managed-paths-test herdr-peer-test herdr-macos-notify-test herdr-scripts-test dc-agent-test nono-agent-test report-agent-session-test mods-test"
test_group_two := "pstack-codex-seat-test reliability-test hash-patterns-test renovate-patterns-test regex-dialect-test ai-writing-hook-test textlint-response-config-test llm-config-test nvim-test wezterm-links-test pi-statusline-test pi-guard-test pi-ai-writing-test nix-injection-hint-test commit-english-test"
test_recipes := test_group_one + " " + test_group_two

# Run every test recipe
test: (_run-all test_recipes)

# Run every test recipe in two parallel groups.
test-parallel: (_run-test-groups test_group_one test_group_two)

_run-test-groups first second:
    #!/usr/bin/env bash
    set -uo pipefail
    just _run-all '{{ first }}' &
    first_pid=$!
    just _run-all '{{ second }}' &
    second_pid=$!
    status=0
    wait "$first_pid" || status=1
    wait "$second_pid" || status=1
    exit "$status"

# just stops at the first failed dependency, which would hide every later result
_run-all recipes:
    #!/usr/bin/env bash
    set -uo pipefail
    failed=()
    for recipe in {{ recipes }}; do
      just "$recipe" || failed+=("$recipe")
    done
    if ((${#failed[@]})); then
      printf '\nfailed: %s\n' "${failed[*]}" >&2
      exit 1
    fi

# Run all formatters
fmt: lua-fmt nix-fmt biome-fmt deno-fmt go-fmt shfmt toml-fmt yaml-fmt pkl-fmt

# Check all formatting (no write)。biome は format と lint をまとめて `biome-ci` (lint 側) で見る
fmt-check: lua-fmt-check nix-fmt-check deno-fmt-check go-fmt-check shfmt-check toml-fmt-check yaml-fmt-check pkl-fmt-check

# Run all linters
lint: nix-lint nix-dead-code lua-lint shellcheck zsh-lint jactionlint zizmor deno-lint type-check go-vet biome-ci markdownlint ai-writing-check toml-check editorconfig gitleaks-smoke-test gitleaks-scan

# List git-tracked Lua files (vendored yazi plugins are excluded)
# lua_dirs だけだと .config/yazi/init.lua や tests/*.lua を取りこぼすため動的に列挙する。
_lua-files:
    @git ls-files '*.lua' | grep -v '^\.config/yazi/plugins/'

# Format Lua files
lua-fmt:
    @just _lua-files | xargs stylua

# Check Lua formatting (no write)
lua-fmt-check:
    @just _lua-files | xargs stylua --check

# Lint Lua files with selene
# tests/test-nvim-config.lua と tests/test-wezterm-links.lua は vim グローバルを使うので nvim の設定で検査する
# .config/yazi/init.lua と .config/rex/init.lua はリポジトリ直下の selene.toml で検査する (各アプリのグローバルはファイル側で許可)
lua-lint:
    @for dir in {{ lua_dirs }}; do \
      echo "selene: $dir"; \
      (cd "$dir" && selene .) || exit $?; \
    done
    @echo "selene: Neovim test scripts"
    @selene --config .config/nvim/selene.toml tests/test-nvim-config.lua tests/test-nix-neovim.lua tests/test-kakehashi.lua
    @echo "selene: tests/test-wezterm-links.lua"
    @selene --config .config/nvim/selene.toml tests/test-wezterm-links.lua
    @echo "selene: .config/yazi/init.lua"
    @selene .config/yazi/init.lua
    @echo "selene: .config/rex/init.lua"
    @selene .config/rex/init.lua

# Format Nix files
nix-fmt:
    alejandra -q .

# Check Nix formatting (no write)
nix-fmt-check:
    alejandra -c .

# Lint Nix files
nix-lint:
    statix check .

# Find unused Nix declarations
nix-dead-code:
    deadnix --fail .

# Evaluate flake outputs and checks without building them
nix-eval:
    # CI と同じく git の fetcher で読み、未追跡のファイルを評価に含めない
    nix flake check . --no-build --impure --no-update-lock-file

# Format JavaScript, TypeScript, and JSON
biome-fmt:
    biome check --write --linter-enabled=false .

# Check formatting, lint, and assists with biome (lefthook の `biome check` と同じ範囲)
biome-ci:
    biome ci .

# Format Go files
go-fmt:
    gofmt -w tools

# Check Go formatting (no write)。gofmt -l は差分があっても exit 0 なので出力の有無で判定する
go-fmt-check:
    @out=$(gofmt -l tools) || exit $?; if [ -n "$out" ]; then echo "$out"; exit 1; fi

# Vet Go packages
go-vet:
    cd tools/agent-hooks && go vet ./...

# The Zeno configuration, dependency fetcher and integration test run in Deno.
deno-fmt:
    deno fmt --single-quote {{ deno_files }}

deno-fmt-check:
    deno fmt --check --single-quote {{ deno_files }}

deno-lint:
    deno lint --no-config {{ deno_files }}

# Claude mods use types supplied by the host and run through mods-test.
type-check: (_run-all "node-check deno-check")

node-check:
    type_package=$(nix build --no-link --print-out-paths .#node-types) && \
        tsc -p tsconfig.json --typeRoots "$type_package/node_modules/@types"

# Editors read tsconfig.json alone and miss node-check's --typeRoots.
# A plain symlink is not a GC root, so rerun this after garbage collection.
link-node-types:
    test ! -e node_modules -o -L node_modules || { echo "node_modules exists and is not a symlink" >&2; exit 1; }
    type_package=$(nix build --no-link --print-out-paths .#node-types) && \
        ln -sfn "$type_package/node_modules" node_modules

deno-check:
    deno check --no-config --no-lock --node-modules-dir=none {{ deno_files }}

# List git-tracked shell scripts (shfmt -f detects them by extension or shebang)
# 手書きのリストだと拡張子なしの bin/* や新規ディレクトリのスクリプトを取りこぼすため動的に列挙する。
# *.zsh は zsh-lint で検査する。
_sh-files:
    @git ls-files -z | xargs -0 shfmt -f | grep -v '\.zsh$'

# Lint shell scripts
shellcheck:
    @just _sh-files | xargs shellcheck -x

# Syntax-check Zsh startup files (shellcheck / shfmt は zsh を解釈しない)
zsh-lint:
    @git ls-files -z '*.zsh' .config/zsh/.zshrc | xargs -0 -n1 zsh -n

# Format shell scripts
shfmt:
    @just _sh-files | xargs shfmt -w

# Check shell script formatting (no write)
shfmt-check:
    @just _sh-files | xargs shfmt -d

# Lint GitHub Actions workflows
jactionlint:
    jactionlint

# Audit GitHub Actions workflows for security issues
# online audit は GitHub API の token を要求するため、手元と CI で結果が揃うよう --offline で固定する
zizmor:
    zizmor --offline .github

# Lint Markdown files (除外は .markdownlintignore が担う)
markdownlint:
    @git ls-files -z '*.md' | xargs -0 markdownlint

# Check changed documents locally, or the full commit range supplied by CI.
ai-writing-check:
    #!/usr/bin/env bash
    if [[ -n ${AI_WRITING_BASE:-} ]]; then
      mode=--base
      if [[ ${GITHUB_EVENT_NAME:-} == push ]]; then
        mode=--push-base
      fi
      bash scripts/check-ai-writing.sh "$mode" "$AI_WRITING_BASE"
    elif [[ ${GITHUB_ACTIONS:-} == true ]]; then
      echo 'AI_WRITING_BASE is required in GitHub Actions.' >&2
      exit 1
    else
      bash scripts/check-ai-writing.sh --worktree
    fi

llm-config-test:
    bash tests/test-codex-launch.sh
    bash tests/test-format-post-tool-use.sh
    bash tests/test-commit-staging.sh
    bash tests/test-herdr-peer-result.sh
    bash tests/test-ai-writing-documents.sh

# Format TOML files
toml-fmt:
    @git ls-files -z '*.toml' | xargs -0 taplo format

# Check TOML formatting (no write)
toml-fmt-check:
    @git ls-files -z '*.toml' | xargs -0 taplo format --check

# Format Pkl files
pkl-fmt:
    @git ls-files -z '*.pkl' | xargs -0 pkl format -w

# Check Pkl formatting (no write)
pkl-fmt-check:
    @git ls-files -z '*.pkl' | xargs -0 pkl format --diff-name-only

# Regenerate agent-guard's Codex test cases from their Pkl source
agent-guard-cases:
    pkl eval tools/agent-hooks/agent-guard/testdata/codex-cases.pkl > tools/agent-hooks/agent-guard/testdata/codex-cases.json

# Verify the committed Codex test cases match their Pkl source
agent-guard-cases-test:
    pkl eval tools/agent-hooks/agent-guard/testdata/codex-cases.pkl | diff -u tools/agent-hooks/agent-guard/testdata/codex-cases.json -

# Validate TOML documents
toml-check:
    @git ls-files -z '*.toml' | xargs -0 taplo check

# Verify built-in Gitleaks rules remain active through the repository config.
# Split the synthetic PAT so scanning this file itself does not flag the canary.
gitleaks-smoke-test:
    @canary='ghp_0123456789abcdef''0123456789abcdef0123'; \
      result_code=0; \
      printf 'token = "%s"\n' "$canary" \
        | gitleaks stdin --config .gitleaks.toml --no-banner --redact >/dev/null 2>&1 \
        || result_code=$?; \
      if [ "$result_code" -ne 1 ]; then \
        echo "gitleaks smoke test failed: expected leak exit code 1, got $result_code" >&2; \
        exit 1; \
      fi

# Scan the full git history for secrets. Lefthook only sees staged files and
# origin/main..HEAD and is bypassed by --no-verify, so CI must do the whole walk.
gitleaks-scan:
    gitleaks git --config .gitleaks.toml --no-banner --redact

# Scan the Home Manager profile for known CVEs. Kept out of check because hits need triage.
# -C limits the scan to runtime dependencies; build-only ones are not installed yet dominate the hits.
vulnix-scan *args:
    vulnix -C -w .vulnix-whitelist.toml {{ args }} "${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/home-manager"

# Format YAML files
yaml-fmt:
    @git ls-files -z '*.yml' '*.yaml' | xargs -0 yamlfmt

# Check YAML formatting (no write)
yaml-fmt-check:
    @git ls-files -z '*.yml' '*.yaml' | xargs -0 yamlfmt -lint

# Check EditorConfig compliance
editorconfig:
    editorconfig-checker

# Run typos spell checker
typos:
    typos

# Fix typos automatically
typos-fix:
    typos -w

# Runs against the deployed plugin, so it is not in test_recipes (CI has none)
# Verify zeno-start-server records the PID of a restarted server
zeno-restart-test:
    zsh tests/test-zeno-restart.zsh "${ZENO_ROOT:-$HOME/.config/zsh/plugins/zeno.zsh}"

# Test Neovim custom plugins (smoke test)
nvim-test:
    nvim --headless --clean -l tests/test-nvim-config.lua

# Exercise the real open-uri callback and shell argument boundary
wezterm-links-test:
    nvim --headless --clean -l tests/test-wezterm-links.lua

# Check the Pi footer never renders wider than the terminal, measured by Pi's own width function
pi-statusline-test:
    PI_TUI="$(dirname "$(readlink -f "$(command -v pi)")")/../lib/node_modules/pi-monorepo/node_modules/@earendil-works/pi-tui/dist/index.js" \
      node --test .config/pi/extensions/statusline.test.ts

# Verify Pi tool-call adaptation and fail-closed guard behavior
pi-guard-test:
    bash tests/test-pi-guard.sh

# Verify the Pi edit/write results carry the AI writing check's report
pi-ai-writing-test:
    node --test .config/pi/extensions/ai-writing.test.ts

# Verify update-hashes.ts rewrites overlay hashes and detects updates against fixtures
hash-patterns-test:
    node --test tests/test-hash-updates.ts
    bash tests/test-detect-hash-updates.sh

# Verify the banned-commands hook (agent-guard) verdicts and its fail-closed behavior
banned-commands-test:
    cd tools/agent-hooks/agent-guard && go test ./...
    bash tests/test-banned-commands.sh

# Verify the Codex Bash hook (agent-guard codex) blocks raw Herdr input and banned commands
codex-guard-test:
    bash tests/test-codex-command-guard.sh

# Verify the AI writing hook blocks, passes, and bails out on the right inputs
ai-writing-hook-test:
    bash tests/test-ai-writing-hook.sh

# Verify which textlint rules the AI writing hook enforces and how they treat decisive inputs
textlint-response-config-test:
    bash tests/test-textlint-response-config.sh

# Validate the match/not_match examples in the Codex rules; Codex only checks them when it loads the files
codex-rules-test:
    git ls-files -z '*.rules' | xargs -0 -I{} codex execpolicy check --rules {} -- true > /dev/null

# Verify `gh api` is auto-allowed only when it is provably read-only
gh-api-guard-test:
    bash tests/test-gh-api-guard.sh

# Verify the commit-msg hook rejects Japanese but allows quoted Japanese
commit-english-test:
    bash tests/test-commit-english.sh

# Verify `''` strings' language hint comments stay one word
nix-injection-hint-test:
    bash tests/test-nix-injection-hints.sh

# Verify edits are refused only when the path resolves into /nix/store
managed-paths-test:
    bash tests/test-check-managed-paths.sh

# Measure the POSIX ERE / Go regexp gap in banned-commands.json for this OS and locale
regex-dialect-check:
    bash tests/check-regex-dialect.sh

# Verify the dialect gap against the OS locale data (変換器そのものは banned-commands-test の go test が見る)
# nix の stdenv-darwin は PATH_LOCALE を nixpkgs のロケールデータへ向け、文字クラスが
# OS 標準と変わる。フックが動くのは devshell の外なので、OS 標準のデータで測る。
regex-dialect-test:
    env -u PATH_LOCALE bash tests/check-regex-dialect.sh

# Verify peer resolution and session bootstrap behavior
herdr-peer-test:
    bash tests/test-herdr-peer.sh

# Verify notification clicks select their own pane and dismissals leave focus alone
herdr-macos-notify-test:
    bash tests/test-herdr-macos-notify.sh

# Verify layout scripts restore panes on failure and pane scripts surface errors
herdr-scripts-test:
    bash tests/test-herdr-scripts.sh

# Verify pstack-codex-seat prints a report only on success and reports a vacancy otherwise
pstack-codex-seat-test:
    bash tests/test-pstack-codex-seat.sh

# Verify dc-agent marks the pane as a devcontainer agent, clears the mark on exit and keeps the exit status
dc-agent-test:
    bash tests/test-dc-agent.sh

# Verify nono-agent refuses unsafe directories, protects what runs outside the sandbox and cleans up
nono-agent-test:
    bash tests/test-nono-agent.sh

# Verify the SessionStart report conditions and the hook entry point that launches them
report-agent-session-test:
    cd tools/agent-hooks/report-agent-session && go test ./...
    bash tests/test-report-agent-session.sh

# A deleted mod leaves its ignored .claude-plugin/types behind, so skip mods with no other file.
# Run every Claude Code mod's tests
mods-test:
    @for dir in .config/claude/mods/*/; do \
      file=$(find "$dir" -path "${dir}.claude-plugin/types" -prune -o -type f -print -quit) || exit $?; \
      [ -n "$file" ] || continue; \
      echo "claude plugin test: $dir"; \
      claude plugin test "$dir" || exit $?; \
    done

# Verify the Claude OTLP receiver, feed, status, Windows watcher, daily and wallpaper scripts, failure handling, and activation retries
reliability-test:
    node --test tests/test-claude-otel.ts
    node --test tests/test-feed-summarize.ts
    node --test tests/test-feed-entries.ts tests/test-feed-opml.ts
    bash tests/test-check-failures.sh
    bash tests/test-codex-config-activation.sh
    bash tests/test-feed-status.sh
    bash tests/test-feed-watch.sh
    bash tests/test-status-dir.sh
    bash tests/test-windows-watch-install.sh
    bash tests/test-status-watch.sh
    bash tests/test-daily.sh
    bash tests/test-wallpaper.sh
    bash tests/test-sync-flake-inputs.sh

# Verify Renovate regex patterns match overlay files
renovate-patterns-test:
    node tests/test-renovate-patterns.ts

# Apply the generated Default profile to karabiner.json
karabiner-build:
    #!/usr/bin/env bash
    set -euo pipefail
    profile=$(mktemp)
    trap 'rm -f "$profile"' EXIT
    just karabiner-dry-run > "$profile"
    bash scripts/apply-karabiner-profile.sh "$profile" "${XDG_CONFIG_HOME:-$HOME/.config}/karabiner/karabiner.json"

# Print the generated Default profile
karabiner-dry-run:
    @nix eval --json --file karabiner-config/profile.nix

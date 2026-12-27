# just --list shows only the last comment line above a recipe, so notes go before the description.

lua_dirs := "config/nvim config/wezterm"
deno_files := "config/zeno/config.ts scripts/fetch-deno-deps.ts tests/test-zeno.ts"

# List available recipes
default:
    @just --list

# Run all checks
check: (_run-all "check-static nix-eval")

# Run all checks except nix-eval (CI entry point; nix-eval is covered by `nix flake check`)
check-static: (_run-all "fmt-check lint typos " + test_recipes)

test_group_one := "banned-commands-test codex-guard-test codex-rules-test managed-paths-test herdr-macos-notify-test herdr-scripts-test dc-agent-test dc-tabs-test nono-agent-test report-agent-session-test mods-test"
test_group_two := "reliability-test hash-patterns-test renovate-patterns-test llm-config-test nvim-test wezterm-links-test pi-statusline-test pi-guard-test nix-injection-hint-test"
test_recipes := test_group_one + " " + test_group_two

# Run the automated test suite
test: (_run-all test_recipes)

# Run the automated test suite in two parallel groups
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

# Run all formatters (flake/treefmt.nix)
fmt:
    nix fmt

# Check all formatting. Unformatted files are rewritten, then reported as a failure
fmt-check:
    nix fmt -- --ci

# Run all linters
lint: nix-lint nix-dead-code lua-lint shellcheck zsh-lint jactionlint zizmor deno-lint type-check go-vet biome-ci markdownlint toml-check hk-validate editorconfig gitleaks-scan

# tests/test-nvim-config.lua と tests/test-wezterm-links.lua は vim グローバルを使うので nvim の設定で検査する
# config/yazi/init.lua と config/rex/init.lua は selene の既定の設定で検査する (各アプリのグローバルはファイル側で許可)
# Lint Lua files with selene
lua-lint:
    @for dir in {{ lua_dirs }}; do \
      echo "selene: $dir"; \
      (cd "$dir" && selene .) || exit $?; \
    done
    @echo "selene: tests/*.lua"
    @selene --config config/nvim/selene.toml tests/*.lua
    @echo "selene: config/yazi/init.lua"
    @selene config/yazi/init.lua
    @echo "selene: config/rex/init.lua"
    @selene config/rex/init.lua

# Lint Nix files
nix-lint:
    statix check .

# Find unused Nix declarations
nix-dead-code:
    deadnix --fail .

# Evaluate flake outputs and checks without building them
nix-eval:
    # CI と同じく git の fetcher で読み、未追跡のファイルを評価に含めない
    nix flake check . --no-build --no-update-lock-file

# Check formatting, lint, and assists with biome (hk の `biome` step と同じ範囲)
biome-ci:
    biome ci .

# Vet Go packages
go-vet:
    cd pkgs/agent-hooks && go vet ./...

# Lint the Zeno configuration, dependency fetcher and integration test, which run in Deno
deno-lint:
    deno lint --no-config {{ deno_files }}

# Claude mods use types supplied by the host and run through mods-test.
# Type-check TypeScript files for Node.js and Deno
type-check: (_run-all "node-check deno-check")

# Type-check TypeScript files for Node.js
node-check:
    type_package=$(nix build --no-link --print-out-paths .#node-types) && \
        tsc -p tsconfig.json --typeRoots "$type_package/node_modules/@types"

# Editors read tsconfig.json alone and miss node-check's --typeRoots.
# A plain symlink is not a GC root, so rerun this after garbage collection.
# Link the Node.js types into node_modules for editors
link-node-types:
    test ! -e node_modules -o -L node_modules || { echo "node_modules exists and is not a symlink" >&2; exit 1; }
    type_package=$(nix build --no-link --print-out-paths .#node-types) && \
        ln -sfn "$type_package/node_modules" node_modules

# Type-check TypeScript files for Deno
deno-check:
    deno check --no-config --no-lock --node-modules-dir=none {{ deno_files }}

# List git-tracked shell scripts (shfmt -f detects them by extension or shebang)
# 手書きのリストだと拡張子なしの pkgs/*/<name> や新規ディレクトリのスクリプトを取りこぼすため動的に列挙する。
# *.zsh は zsh-lint で検査する。
_sh-files:
    @git ls-files -z | xargs -0 shfmt -f | grep -v '\.zsh$'

# Lint shell scripts
shellcheck:
    @just _sh-files | xargs shellcheck -x

# Syntax-check Zsh files (shellcheck / shfmt は zsh を解釈しない)
zsh-lint:
    @git ls-files -z '*.zsh' config/zsh/.zshrc | xargs -0 -n1 zsh -n

# Lint GitHub Actions workflows
jactionlint:
    jactionlint

# online audit は GitHub API の token を要求するため、手元と CI で結果が揃うよう --offline で固定する
# Audit GitHub Actions workflows for security issues
zizmor:
    zizmor --offline .github

# Lint Markdown files
markdownlint:
    @git ls-files -z '*.md' | xargs -0 markdownlint

# Verify the Claude Code and Codex status lines, file suggestions, the Codex launcher and commits of partially staged files
llm-config-test:
    bash tests/test-claude-statusline.sh
    bash tests/test-file-suggestion.sh
    bash tests/test-codex-launch.sh
    node --test tests/test-codex-statusline.ts
    bash tests/test-commit-staging.sh

# Validate TOML documents
toml-check:
    @git ls-files -z '*.toml' | xargs -0 taplo check

# Offline, a package:// URL that is not in the Pkl cache fails, so CI (empty
# cache) catches a URL that drifts from the installed hk.
# Validate the hk config
hk-validate:
    HK_PKL_OFFLINE=1 hk validate

# hk only sees staged files and origin/main..HEAD and is bypassed by --no-verify,
# so CI must do the whole walk.
# Scan the full git history for secrets
gitleaks-scan:
    gitleaks git --no-banner --redact

# Kept out of check because hits need triage.
# -C limits the scan to runtime dependencies; build-only ones are not installed yet dominate the hits.
# Scan the Home Manager profile for known CVEs
vulnix-scan *args:
    vulnix -C -w tests/vulnix-whitelist.toml {{ args }} "${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/home-manager"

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

# The results depend on timing, so it is not in test_recipes
# Verify keys typed while Zsh starts take effect, and measure the delays
zsh-startup-test *args:
    zsh scripts/check-zsh-startup.zsh {{ args }}

# Test Neovim custom plugins (smoke test)
nvim-test:
    nvim --headless --clean -l tests/test-nvim-config.lua

# Exercise the real open-uri callback and shell argument boundary
wezterm-links-test:
    nvim --headless --clean -l tests/test-wezterm-links.lua

# Check the Pi footer never renders wider than the terminal, measured by Pi's own width function
pi-statusline-test:
    PI_TUI="$(dirname "$(readlink -f "$(command -v pi)")")/../lib/node_modules/pi-monorepo/node_modules/@earendil-works/pi-tui/dist/index.js" \
      node --test config/pi/extensions/statusline.test.ts

# Verify Pi tool-call adaptation and fail-closed guard behavior
pi-guard-test:
    bash tests/test-pi-guard.sh

# Verify update-hashes.ts rewrites overlay hashes and detects updates against fixtures
hash-patterns-test:
    node --test tests/test-hash-updates.ts

# Verify the banned-commands hook (agent-guard) verdicts and its fail-closed behavior
banned-commands-test:
    cd pkgs/agent-hooks/agent-guard && go test ./...
    bash tests/test-banned-commands.sh

# Verify the Codex hook (agent-guard codex) verdicts and the PreToolUse hooks each environment installs
codex-guard-test:
    bash tests/test-codex-command-guard.sh

# Validate the match/not_match examples in the Codex rules; Codex only checks them when it loads the files
codex-rules-test:
    git ls-files -z '*.rules' | xargs -0 -I{} codex execpolicy check --rules {} -- true > /dev/null

# Verify `''` strings' language hint comments stay one word
nix-injection-hint-test:
    bash tests/test-nix-injection-hints.sh

# Verify edits are refused only when the path resolves into /nix/store
managed-paths-test:
    bash tests/test-check-managed-paths.sh

# Verify notification clicks select their own pane and dismissals leave focus alone
herdr-macos-notify-test:
    bash tests/test-herdr-macos-notify.sh

# Verify pane scripts surface errors and are placed without the Herdr module
herdr-scripts-test:
    bash tests/test-herdr-scripts.sh
    bash tests/test-terminal-script-placement.sh

# Verify dc-agent marks the pane as a devcontainer agent, clears the mark on exit and keeps the exit status
dc-agent-test:
    bash tests/test-dc-agent.sh

[doc('Verify dc-tabs survives hostile or late requests from the container and closes tabs it failed to start')]
dc-tabs-test:
    nix shell --inputs-from . nixpkgs#coreutils --command bash tests/test-dc-tabs.sh

# Verify nono-agent refuses unsafe directories, protects what runs outside the sandbox and cleans up
nono-agent-test:
    bash tests/test-nono-agent.sh
    bash tests/test-nono-agent-watch.sh

# Verify the SessionStart hook reports through Herdr's own hooks, except from the shared Codex daemon
report-agent-session-test:
    bash tests/test-report-agent-session.sh

# A deleted mod leaves its ignored .claude-plugin/types behind, so skip mods with no other file.
# `validate` reports type errors as warnings, which only --strict turns into failures.
# Type-check and test every Claude Code mod
mods-test:
    @for dir in config/claude/mods/*/; do \
      file=$(find "$dir" -path "${dir}.claude-plugin/types" -prune -o -type f -print -quit) || exit $?; \
      [ -n "$file" ] || continue; \
      echo "claude plugin validate and test: $dir"; \
      report=$(claude plugin validate --strict "$dir") || { echo "$report"; exit 1; }; \
      claude plugin test "$dir" || exit $?; \
    done

[doc('Verify the Claude OTLP receiver, feed, status, Windows watcher, WSL opener, flake-outdated, and daily scripts, failure handling, and activation retries')]
reliability-test:
    node --test tests/test-claude-otel.ts
    node --test tests/test-feed-entries.ts tests/test-feed-opml.ts
    bash tests/test-check-failures.sh
    bash tests/test-codex-config-activation.sh
    bash tests/test-claude-settings-activation.sh
    bash tests/test-feed-status.sh
    bash tests/test-feed-watch.sh
    bash tests/test-status-dir.sh
    bash tests/test-wsl-open.sh
    bash tests/test-flake-outdated.sh
    bash tests/test-ime-watch-install.sh
    bash tests/test-status-watch.sh
    bash tests/test-daily.sh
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
    bash pkgs/karabiner-config/apply-karabiner-profile.sh "$profile" "${XDG_CONFIG_HOME:-$HOME/.config}/karabiner/karabiner.json"

# Print the generated Default profile
karabiner-dry-run:
    @nix eval --json --file pkgs/karabiner-config/profile.nix

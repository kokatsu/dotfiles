# kokatsu's dotfiles

[![CI](https://github.com/kokatsu/dotfiles/actions/workflows/check.yml/badge.svg)](https://github.com/kokatsu/dotfiles/actions/workflows/check.yml)
[![NixOS](https://img.shields.io/badge/NixOS-5277C3?style=flat&logo=nixos&logoColor=white)](https://nixos.org)
[![Home Manager](https://img.shields.io/badge/Home_Manager-5277C3?style=flat&logo=nixos&logoColor=white)](https://github.com/nix-community/home-manager)
[![Checked with Biome](https://img.shields.io/badge/Checked_with-Biome-60a5fa?style=flat&logo=biome)](https://biomejs.dev)

Dotfiles repository for managing shell and tool configurations across macOS and Linux systems using **Nix + Home Manager** with Flakes.

## Features

- 🔄 **Declarative & Reproducible** - All configurations managed through Nix Flakes
- 🖥️ **Multi-platform** - Supports Linux (x86_64, aarch64) and macOS ARM (Apple Silicon)
- 📦 **Unified Package Management** - All CLI tools installed via Home Manager
- 🔗 Automated Symlinks - Dotfiles automatically linked to `~/.config/`

## Setup

### Prerequisites

- macOS (arm64) or Linux (x86_64 / aarch64)
- curl (for Nix installer)

### Installation

```bash
# Install Nix (using Determinate Systems installer)
curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install

# Clone the repository
git clone https://github.com/kokatsu/dotfiles.git ~/dotfiles
cd ~/dotfiles

# Build and activate Home Manager configuration
DOTFILES_DIR="$PWD" nix run home-manager -- switch --flake . --impure
```

## Usage

### Apply Configuration Changes

```bash
# User environment (packages / dotfiles) on both Linux and macOS.
# Set this to the actual repository path on each PC.
DOTFILES_DIR="$HOME/dotfiles" home-manager switch --flake "$HOME/dotfiles" --impure

# macOS system settings + Homebrew (quit Chrome first: casks get upgraded in place)
sudo HOSTNAME=$(hostname -s) DOTFILES_DIR="$HOME/dotfiles" darwin-rebuild switch --flake "$HOME/dotfiles" --impure
```

### Update Packages

Run these commands before committing the updated `flake.lock`. Use `node scripts/update-deno-deps.ts --all` to regenerate Zeno's dependency lock from the pinned Zeno source.

```bash
nix flake update
node scripts/update-deno-deps.ts HEAD
DOTFILES_DIR="$HOME/dotfiles" home-manager switch --flake "$HOME/dotfiles" --impure
```

### Development

```bash
nix develop        # Enter development shell with every linter / formatter
just check         # Format check, lint, typos, script tests, and flake evaluation
just fmt           # Format everything (Nix, Lua, shell, TOML, YAML, JSON, TypeScript)
just               # List all recipes
```

Lefthook runs a subset of these on commit and push (formatters, linters, gitleaks, commitlint); the script tests and flake evaluation only run through `just check` and CI.

Open the devcontainer from a checkout with a `.git` directory so it can mount `.git/hooks` and `.git/config` read-only.

CI builds the flake checks on Linux x86_64, Linux ARM64, and macOS ARM64.
Linux checks also build a WSL Home Manager configuration and verify its generated
watch services, timers, and command paths. They do not start WSL or activate the
configuration on Windows.
MoonBit is installed only on Linux x86_64 and macOS ARM64 because the pinned
MoonBit overlay does not support Linux ARM64.

## Directory Structure

```text
.
├── flake.nix          # Flake outputs and Home Manager/nix-darwin builders
├── flake.lock         # Locked dependencies for reproducibility
├── justfile           # Task runner: checks, formatters, tests
├── nix/
│   ├── home/          # Home Manager modules (packages, files, programs, services)
│   ├── darwin/        # macOS system and Homebrew configuration
│   └── overlays/      # Custom packages and upstream workarounds
├── bin/               # User scripts, linked to ~/.local/bin/scripts and on PATH
├── scripts/           # CI and development scripts, helpers for bin/, and files embedded in Nix packages
├── tests/             # Tests run by just and Nix, shared test helpers, and fixtures
├── tools/             # Sources of tools built in this repository (packaged by nix/overlays/)
├── windows/           # Windows-side listeners driven from WSL (IME and Slack notification watchers)
├── karabiner-config/  # Karabiner-Elements rules written with karabiner.ts
└── .config/           # Dotfile sources linked by Home Manager
    ├── zsh/           # Zsh shell configuration
    ├── nvim/          # Neovim configuration
    ├── wezterm/       # WezTerm terminal configuration
    ├── claude/        # Claude Code settings, hooks, and skills
    └── ...            # Other tool configurations
```

Static application settings live in `nix/home/programs/`. Home Manager generates
Git, Ghostty, ripgrep, Starship, Yazi, markdown-oxide, ov, Taplo,
psql, Vim, Claude Code keybindings, and the Codex base configuration from Nix.
Edit these modules, then run `home-manager switch --flake . --impure` to apply them.

For Biome, edit the root `.biome.jsonc`. Keep it valid JSON so Home Manager
can read it. The global config inherits only `$schema`, `linter`, `formatter`,
`javascript`, and `markdown`. Markdown formatting is disabled to preserve the
YAML frontmatter in `SKILL.md` and `.claude/rules/*.md` files.

Yazi plugins come from nixpkgs `yaziPlugins` where available; the remaining
plugins are vendored under `.config/yazi/`, and the flavors come from the
`yazi-flavors` flake input. All are installed through `programs.yazi`; update
them via `nix flake update` or in Git instead of using `ya pkg`.
Yazi's `init.lua` and `git-changes.sh` also need
`home-manager switch --flake . --impure` after editing to apply the changes.
Lua, shell scripts, and repository tooling configurations remain under `.config/`.

Home Manager links `~/.config/zsh/config.d` and `functions.d` to `.config/zsh/` in the checkout. Before the first switch to this layout, move any existing directories at the link destinations out of the way. Copy the local files you want to keep into the corresponding directories in the checkout and check for conflicting names first.

Neovim's lazy.nvim, blink.cmp, fff.nvim, Pkl plugin, and Tree-sitter parsers
are built by Nix and linked under `~/.local/share/nvim/nix-plugins/`.
Other Lua plugins still use `lazy-lock.json` and `:Lazy`.
zeno.zsh uses fixed Deno/npm dependencies from the Nix store.
Ruby LSP and its Rails/RuboCop gems are fixed in `nix/ruby/ruby-lsp/`;
Neovim uses `RUBY_LSP_COMMAND` to avoid a user-installed gem taking precedence.
Karabiner's managed Default profile is built by Nix, then merged into the
writable JSON while retaining other profiles and GUI settings.

Renovate PRs regenerate the Zeno Deno lock and dependency hash and the Ruby gemsets in `pr.yml`.

Claude Code's `settings.json` keeps its writable repository link. Codex receives
a writable copy of its generated configuration and preserves the existing local
state sections during activation.

## License

MIT. Third-party notices are listed in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

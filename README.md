# dotfiles

[![CI](https://github.com/kokatsu/dotfiles/actions/workflows/check.yml/badge.svg)](https://github.com/kokatsu/dotfiles/actions/workflows/check.yml)

Dotfiles for macOS and WSL, managed with Nix flakes, Home Manager, and nix-darwin.

## Setup

Install Nix with the [Determinate Nix Installer](https://github.com/DeterminateSystems/nix-installer), then run:

```bash
# Some settings link directly into ~/dotfiles, so clone it there
git clone https://github.com/kokatsu/dotfiles.git ~/dotfiles
cd ~/dotfiles
nix run home-manager -- switch --flake '.#mac'   # use '.#wsl' on WSL
```

Host and user names are defined in `flake/hosts.nix`.

Install the pstack plugin for Claude Code once, after the first switch:

```bash
claude plugin marketplace add "${XDG_DATA_HOME:-$HOME/.local/share}/claude-marketplaces/cursor-plugins"
claude plugin install pstack@cursor-plugins
```

## Usage

```bash
home-manager switch --flake '.#mac'          # apply packages and dotfiles
sudo darwin-rebuild switch --flake '.#mac'   # apply macOS system settings and Homebrew

nix develop   # enter the dev shell
just check    # lint, test, and evaluate the flake
just fmt      # format
```

When updating dependencies, regenerate the Zeno lock too:

```bash
nix flake update
node scripts/update-deno-deps.ts HEAD
```

## Layout

| Path | Contents |
| --- | --- |
| `flake/` | Hosts, checks, and the dev shell |
| `modules/` | Home Manager and nix-darwin modules |
| `config/` | Tool configuration files |
| `pkgs/` | Custom commands |
| `overlays/` | Added and patched packages |
| `scripts/` | Scripts for CI and development |
| `checks/` and `tests/` | Checks and tests |

## License

[MIT](LICENSE). Third-party notices are in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

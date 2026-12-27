# dotfiles

[![CI](https://github.com/kokatsu/dotfiles/actions/workflows/check.yml/badge.svg)](https://github.com/kokatsu/dotfiles/actions/workflows/check.yml)

Dotfiles for macOS and WSL, managed with Nix flakes, Home Manager, and nix-darwin.

## Setup

Install Nix with the [Determinate Nix Installer](https://github.com/DeterminateSystems/nix-installer), then clone this repository:

```bash
# Some settings link directly into ~/dotfiles, so clone it there
git clone https://github.com/kokatsu/dotfiles.git ~/dotfiles
cd ~/dotfiles
```

On macOS, install [Homebrew](https://brew.sh) and apply nix-darwin first, because Home Manager relies on its Nix settings:

```bash
# nix-darwin stops if this file from the Nix installer is still there
sudo mv /etc/nix/nix.custom.conf{,.before-nix-darwin}
sudo nix run nix-darwin -- switch --flake '.#mac'
```

Then apply Home Manager, with `.#wsl` instead of `.#mac` on WSL:

```bash
nix run home-manager -- switch --flake '.#mac'
```

Run `hk install` in a new shell to enable the Git hooks.

Host and user names are defined in `flake/hosts.nix`.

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
| `flake/` | Hosts, flake checks, and the dev shell |
| `modules/` | Home Manager and nix-darwin modules |
| `config/` | Tool configuration files |
| `pkgs/` | Custom commands |
| `overlays/` | Added and patched packages |
| `scripts/` | Scripts for CI and development |
| `tests/` | Checks and tests |

## License

[MIT](LICENSE). Third-party notices are in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

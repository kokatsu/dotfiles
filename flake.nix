{
  description = "Nix-managed dotfiles for macOS and Linux";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-darwin = {
      url = "github:nix-darwin/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    catppuccin = {
      url = "github:catppuccin/nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    cc-statusline = {
      url = "github:kokatsu/cc-statusline";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Renovate: datasource=github-releases depName=coko7/latuicon
    latuicon = {
      url = "github:coko7/latuicon/v0.1.9";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # prefix バーの描画パッチを適用するため公式ソースからビルドする。
    # Rust/Zig は上流の nixpkgs とツールチェーンの組み合わせを使う。
    # 更新時はタグを変更し、描画パッチの適用を確認する。
    # Renovate: datasource=github-releases depName=herdrdev/herdr
    herdr-src = {
      url = "github:herdrdev/herdr/v0.9.5";
    };

    # herdr の numbering プラグイン。dotfiles から切り出した別リポジトリで、
    # herdr plugin link に実パスを渡す必要があるため flake ではなくソースとして取り込む
    # (pin を変えない限り store パスが変わらないので登録が陳腐化しない)。
    # 更新: nix flake update herdr-numbering
    # https://github.com/kokatsu/herdr-numbering
    herdr-numbering = {
      url = "github:kokatsu/herdr-numbering";
      flake = false;
    };

    # Codex と Claude Code の pstack プラグイン。どちらもこの input をローカル marketplace として読む。
    # 更新: nix flake update cursor-plugins
    # https://github.com/cursor/plugins
    cursor-plugins = {
      url = "github:cursor/plugins";
      flake = false;
    };

    # yazi の ANSI エスケープシーケンスのプレビュー。dotfiles から切り出した別リポジトリ
    # 更新: nix flake update ansi-preview
    # https://github.com/kokatsu/ansi-preview.yazi
    ansi-preview = {
      url = "github:kokatsu/ansi-preview.yazi";
      flake = false;
    };

    # yazi の Catppuccin flavor (modules/home/programs/yazi.nix が配置する)。
    # catppuccin/nix の yazi port は theme.toml 形式で、dark/light の flavor を同時に指定できない
    # 更新: nix flake update yazi-flavors
    # https://github.com/yazi-rs/flavors
    yazi-flavors = {
      url = "github:yazi-rs/flavors";
      flake = false;
    };

    # Rex の公式 flake (release binary を包んだもの)。GUI アプリは含まない (Homebrew の rex-app cask で入れる)。
    # 更新: nix flake update rex
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Zsh プラグインのうち nixpkgs 未収録のもの (modules/home/programs/zsh.nix が配置する)
    # 更新: nix flake update <name>
    zim-environment = {
      url = "github:zimfw/environment";
      flake = false;
    };
    zim-git = {
      url = "github:zimfw/git";
      flake = false;
    };
    zim-input = {
      url = "github:zimfw/input";
      flake = false;
    };
    zim-termtitle = {
      url = "github:zimfw/termtitle";
      flake = false;
    };
    zim-utility = {
      url = "github:zimfw/utility";
      flake = false;
    };
    zim-completion = {
      url = "github:zimfw/completion";
      flake = false;
    };
    zsh-evalcache = {
      url = "github:mroth/evalcache";
      flake = false;
    };
    zeno-zsh = {
      url = "github:yuki-yano/zeno.zsh";
      flake = false;
    };
    lazy-nvim = {
      url = "github:folke/lazy.nvim/main";
      flake = false;
    };
    tmux-grammar = {
      url = "github:Freed-Wu/tree-sitter-tmux";
      flake = false;
    };
    pkl-neovim = {
      url = "github:apple/pkl-neovim/main";
      flake = false;
    };
  };

  outputs = inputs:
    inputs.flake-parts.lib.mkFlake {inherit inputs;} {
      # x86_64-darwin (Intel Mac) は不使用のため除外
      systems = ["aarch64-darwin" "x86_64-linux" "aarch64-linux"];
      imports = [
        ./flake/pkgs.nix
        ./flake/hosts.nix
        ./flake/checks.nix
        ./flake/dev-shell.nix
        ./flake/hash-manifest.nix
        ./flake/treefmt.nix
      ];
    };
}

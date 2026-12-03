{
  description = "Nix-managed dotfiles for macOS and Linux";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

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
      url = "github:coko7/latuicon/v0.1.8";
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

    # herdr の nvim サイドバープラグイン (Rust)。nix/overlays/herdr.nix でビルドする。
    # Cargo.lock を cargoLock.lockFile で直接読むため、更新時に hash の書き換えは要らない
    # Renovate: datasource=github-releases depName=ChmaraX/herdr-nvim
    herdr-nvim-src = {
      url = "github:ChmaraX/herdr-nvim/v1.3.1";
      flake = false;
    };

    # Codex の pstack プラグイン。Codex はこのリポジトリの .claude-plugin/marketplace.json を
    # ローカル marketplace として読める。
    # 更新: nix flake update cursor-plugins
    # https://github.com/cursor/plugins
    cursor-plugins = {
      url = "github:cursor/plugins";
      flake = false;
    };

    # yazi の Catppuccin flavor (nix/home/programs/yazi.nix が配置する)。
    # catppuccin/nix の yazi port は theme.toml 形式で、dark/light の flavor を同時に指定できない
    # 更新: nix flake update yazi-flavors
    # https://github.com/yazi-rs/flavors
    yazi-flavors = {
      url = "github:yazi-rs/flavors";
      flake = false;
    };

    # MoonBit ツールチェーン (公式 nixpkgs 未収録のためコミュニティ overlay を使用)
    # https://github.com/moonbit-community/moonbit-overlay
    # overlay 自体は master 追従 (パッケージング修正を取り込む) だが、
    # MoonBit のバージョンは nix/home/packages.nix の属性パスでピン留めする
    moonbit-overlay = {
      url = "github:moonbit-community/moonbit-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Zsh プラグインのうち nixpkgs 未収録のもの (nix/home/programs/zsh.nix が配置する)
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
    moonbit-grammar = {
      url = "github:moonbitlang/tree-sitter-moonbit/main";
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

  outputs = inputs @ {
    self,
    nixpkgs,
    nix-darwin,
    home-manager,
    catppuccin,
    ...
  }: let
    # 環境変数から読み込み (--impure フラグが必要)
    # sudo実行時はSUDO_USERを優先
    sudoUser = builtins.getEnv "SUDO_USER";
    username = builtins.getEnv "USER";
    hostname = builtins.getEnv "HOSTNAME";
    # out-of-store symlink 用の実パス。PCごとに配置場所が異なるため
    # DOTFILES_DIR で明示できるようにし、未指定時だけカレントディレクトリを使う。
    dotfilesDirOverride = builtins.getEnv "DOTFILES_DIR";
    validDotfilesDir = let
      dir =
        if dotfilesDirOverride != ""
        then dotfilesDirOverride
        else builtins.getEnv "PWD";
    in
      if !lib.hasPrefix "/" dir
      then throw "Set DOTFILES_DIR to the absolute dotfiles checkout path, or run from the checkout with --impure."
      else if !builtins.pathExists "${dir}/flake.nix" || !builtins.pathExists "${dir}/nix/home/default.nix"
      then throw "Expected flake.nix and nix/home/default.nix at ${dir}. Set DOTFILES_DIR to the absolute dotfiles checkout path."
      else dir;

    # x86_64-darwin (Intel Mac) は不使用のため除外
    darwinSystems = ["aarch64-darwin"];
    linuxSystems = ["x86_64-linux" "aarch64-linux"];
    allSystems = darwinSystems ++ linuxSystems;

    finalUsername =
      if sudoUser != ""
      then sudoUser
      else if username == "" || username == "root"
      then "user"
      else username;
    finalHostname =
      if hostname == ""
      then "nixos"
      else hostname;

    # 現在のシステムを検出 (--impure 必須)
    inherit (builtins) currentSystem;

    inherit (nixpkgs) lib;
    forAllSystems = lib.genAttrs allSystems;

    customOverlays = import ./nix/overlays {inherit inputs;};
    devPkgs = forAllSystems (system:
      import nixpkgs {
        inherit system;
        config.allowUnfree = true;
        overlays = [
          # `just check-static` の textlint テストが使う。ルール本体は overlay 側で
          # 供給されるため、textlint-with-rules だけでは解決できない。
          customOverlays.textlint-rule-preset-ai-writing
          customOverlays.textlint-with-rules
          # Pkl の format と eval の結果を Home Manager の pkl と揃える
          customOverlays.pkl
          customOverlays.claude-code
        ];
      });

    commonOverlays =
      [
        # upstream overlay (pkgs.moonbit-bin.* を生やす)
        inputs.moonbit-overlay.overlays.default
      ]
      ++ builtins.attrValues customOverlays;

    # Home Manager 構成の共通ビルダー (CI と実ユーザーの両方が使う)。
    # system は必ず引数で受け取り、内部で builtins.currentSystem を参照しない。
    # pure な `nix flake check` が checks.<system>.home を評価できるようにするため。
    mkHomeConfig = {
      system,
      username,
      isCI,
      validDotfilesDir,
      isWSL ? !isCI && builtins.elem system linuxSystems && (builtins.getEnv "WSL_DISTRO_NAME" != "" || builtins.getEnv "WSL_INTEROP" != ""),
    }:
      home-manager.lib.homeManagerConfiguration {
        pkgs = import nixpkgs {
          inherit system;
          config.allowUnfree = true;
          overlays = commonOverlays;
        };
        modules = [
          ./nix/home
          catppuccin.homeModules.catppuccin
          inputs.nix-index-database.homeModules.nix-index
        ];
        extraSpecialArgs = {
          inherit inputs self username isCI isWSL validDotfilesDir;
          isDevcontainer = false;
        };
      };

    # .devcontainer でエージェントの設定を配置する構成 (nix/devcontainer/home.nix)
    mkDevcontainerHome = {
      system,
      validDotfilesDir,
    }:
      home-manager.lib.homeManagerConfiguration {
        pkgs = import nixpkgs {
          inherit system;
          config.allowUnfree = true;
          overlays = commonOverlays;
        };
        modules = [
          ./nix/devcontainer/home.nix
          catppuccin.homeModules.catppuccin
        ];
        extraSpecialArgs = {
          inherit inputs validDotfilesDir;
          isDevcontainer = true;
        };
      };

    mkCIConfig = {
      system,
      isWSL ? false,
    }:
      mkHomeConfig {
        inherit system isWSL;
        username = "ci";
        isCI = true;
        validDotfilesDir = "/tmp/dotfiles";
      };

    mkNeovimCheck = system: let
      pkgs = import nixpkgs {
        inherit system;
        overlays = [customOverlays.kakehashi customOverlays.lazy-nvim customOverlays.pkl-neovim customOverlays.treesitter-nvim];
      };
    in
      pkgs.runCommand "nix-neovim-check" {nativeBuildInputs = [pkgs.neovim];} ''
        export XDG_DATA_HOME=$TMPDIR/data
        export XDG_CACHE_HOME=$TMPDIR/cache
        export XDG_STATE_HOME=$TMPDIR/state
        mkdir -p "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME"
        nvim --headless --clean -l ${./tests/test-nix-neovim.lua} \
          ${pkgs.lazy-nvim} ${pkgs.vimPlugins.blink-cmp} ${pkgs.treesitter-nvim} ${pkgs.pkl-neovim} ${./.config/nvim/after}
        nvim --headless --clean -l ${./tests/test-kakehashi.lua} \
          ${pkgs.kakehashi}/bin/kakehashi ${pkgs.kakehashi-config} ${pkgs.kakehashi-grammars} ${./.config/nvim/after/lsp/kakehashi.lua}
        touch "$out"
      '';

    mkKarabinerCheck = system:
      (import nixpkgs {
        inherit system;
        overlays = [customOverlays.karabiner-config];
      }).karabiner-config;

    mkDarwinConfig = username:
      nix-darwin.lib.darwinSystem {
        system = "aarch64-darwin";
        modules = [./nix/darwin];
        specialArgs = {
          inherit inputs username;
        };
      };

    # CI の hash 検証用マニフェスト。
    # binary-releases.nix の mkBinaryRelease 製パッケージを attrNames で自動収集し、
    # 各パッケージの passthru.hashTargets (全プラットフォームの url + 現在の hash) を
    # JSON で公開する。`.github/workflows/pr.yml` の verify ステップが
    # `nix eval --json .#lib.hashUpdateManifest` で読み取り、汎用ループで照合する。
    # 新しい binary ツールを追加しても、ここと CI の編集は不要 (overlay 定義だけで完結)。
    hashUpdateManifest = let
      # binary-releases.nix の overlay 群は nixpkgs (prev) のみに依存し相互依存も
      # ないため、moonbit-overlay 等の input を巻き込まず最小構成で評価できる。
      binaryReleaseOverlays = import ./nix/overlays/binary-releases.nix;
      manifestPkgs = import nixpkgs {
        system = "x86_64-linux";
        config.allowUnfree = true;
        overlays = builtins.attrValues binaryReleaseOverlays;
      };
      binaryNames = builtins.attrNames binaryReleaseOverlays;
    in
      lib.filterAttrs (_: v: v != null)
      (lib.genAttrs binaryNames (n: manifestPkgs.${n}.hashTargets or null));
  in {
    # macOS (nix-darwin: システム設定 + Homebrew のみ)
    # ユーザー環境 (packages / dotfiles) は Linux と同じく standalone の
    # homeConfigurations で管理する。darwin-rebuild から分離することで、
    # Nix パッケージの日常更新に Homebrew の upgrade を巻き込まない。
    darwinConfigurations.${finalHostname} = mkDarwinConfig finalUsername;

    # home-manager設定 (実際のユーザー用。自動システム検出、--impure必須)。
    # `builtins.currentSystem` は impure 評価時のみ存在するため、`nix flake check`
    # などの pure 評価がこの属性を素通りするよう存在チェックで公開を絞る。
    # CI 用の設定はここではなく `checks.<system>.home` で公開する。system 名前空間を
    # 持たない homeConfigurations に置くと `nix flake check` が他 system 分まで強制
    # 評価し、catppuccin の IFD (importTOML) が異 platform のビルドを要求して落ちる。
    homeConfigurations = lib.optionalAttrs (builtins ? currentSystem) {
      ${finalUsername} = mkHomeConfig {
        system = currentSystem;
        username = finalUsername;
        isCI = false;
        inherit validDotfilesDir;
      };
      # コンテナ内で .devcontainer/apply-home.sh が適用する
      devcontainer = mkDevcontainerHome {
        system = currentSystem;
        inherit validDotfilesDir;
      };
    };

    # `nix flake check`をHome Manager / nix-darwinの入口にする。
    checks = forAllSystems (system: let
      home = mkCIConfig {inherit system;};
      wslHome = mkCIConfig {
        inherit system;
        isWSL = true;
      };
    in
      {
        karabiner = mkKarabinerCheck system;
        home = home.activationPackage;
        neovim = mkNeovimCheck system;
        # flake checkはdevShellを通常は評価するだけなので、checksからも参照して
        # CIで開発環境そのものをビルドする。
        dev-shell = self.devShells.${system}.default;
      }
      // lib.optionalAttrs (builtins.elem system linuxSystems) {
        home-wsl = wslHome.activationPackage;
        devcontainer-home =
          (mkDevcontainerHome {
            inherit system;
            validDotfilesDir = "/tmp/dotfiles";
          }).activationPackage;
        wsl-services = import ./nix/checks/wsl-services.nix {
          pkgs = devPkgs.${system};
          inherit (wslHome) config;
          plainConfig = home.config;
        };
      }
      // lib.optionalAttrs (builtins.elem system darwinSystems) {
        darwin = (mkDarwinConfig "ci").system;
      });

    packages = forAllSystems (system: let
      pkgs = devPkgs.${system};
      # Renovate は追わないので手で上げる。@types/node を上げたら、その
      # package.json が要求する undici-types の範囲に合わせて下も見直す
      nodeTypes = pkgs.fetchurl {
        url = "https://registry.npmjs.org/@types/node/-/node-24.19.2.tgz";
        hash = "sha512-93d49wCWJkCyN87MxLpNN6KXPCwFw7bVUg79mGUV1OS40JGWwVCr8n61DXCSqz7CV6/VfPkb7xec7uP2M+QHWQ==";
      };
      undiciTypes = pkgs.fetchurl {
        url = "https://registry.npmjs.org/undici-types/-/undici-types-7.24.6.tgz";
        hash = "sha512-WRNW+sJgj5OBN4/0JpHFqtqzhpbnV0GuB+OozA9gCL7a993SmU+1JBZCzLNxYsbMfIeDL+lTsphD5jN5N+n0zg==";
      };
    in {
      node-types = pkgs.runCommand "dotfiles-node-types" {} ''
        modules=$out/node_modules
        mkdir -p "$modules/@types/node" "$modules/undici-types"
        tar -xzf ${nodeTypes} --strip-components=1 -C "$modules/@types/node"
        tar -xzf ${undiciTypes} --strip-components=1 -C "$modules/undici-types"
      '';
    });

    devShells = forAllSystems (system: let
      pkgs = devPkgs.${system};
    in {
      # `just check-static` が必要とするツールを全て揃える。CI の lint job は
      # `nix develop --command just check-static` でこのシェルを使うため、
      # ここが手元と CI の lint ツールチェーンの single source of truth になる。
      default = pkgs.mkShell {
        packages = with pkgs;
          [
            neovim # Plugin smoke tests
            nil # Nix LSP
            nixd # Alternative Nix LSP
            just # Task runner
            git # just の _sh-files がファイル列挙に使う
            lefthook # Commit staging regression test

            # Nix
            alejandra # Nix formatter
            deadnix # Nix dead code finder
            statix # Nix linter

            # Lua
            stylua # Lua formatter
            selene # Lua linter

            # Shell
            bash # Shell regression tests
            zsh # `just zsh-lint` (zsh -n)
            jq # Feed state regression tests
            fzf # herdr search-target regression tests
            yq-go # Feed XML / OPML regression tests
            shellcheck # シェルスクリプト linter
            shfmt # シェルスクリプト formatter

            # Go (tools/agent-hooks)
            go # gofmt / go vet / go test

            # Web / TypeScript
            biome # formatter + linter
            deno # Zeno configuration and tests
            typescript # tsc for Node scripts and Pi extensions
            claude-code
            codex # `just codex-rules-test` (execpolicy)
            nodejs_24 # Pi and feed tests
            pi-coding-agent # `just pi-statusline-test` が pi-tui の幅計算を基準にする

            # Markup / config
            markdownlint-cli # Markdown linter
            taplo # TOML formatter + linter
            pkl # Pkl formatter + test case generator
            textlint-with-rules # 日本語校正 (AI 文体 hook のテストが使う)
            yamlfmt # YAML formatter
            zizmor # GitHub Actions セキュリティ linter
            jactionlint # GitHub Actions linter (actionlint fork)

            # Cross-cutting
            editorconfig-checker # EditorConfig 準拠チェッカー
            gitleaks # Secret detection and configuration smoke test
            vulnix # `just vulnix-scan` (CVE scan of the Home Manager profile)
            bundix # Ruby LSP Gemfile.lock / gemset.nix regeneration
            typos # タイポ検出
          ]
          ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [pkgs.util-linux]; # feed state tests (flock)
      };
    });

    formatter = forAllSystems (system: devPkgs.${system}.alejandra);

    # CIのhash検証用データ。標準のlib出力配下に置き、flake checkの
    # unknown-output警告を発生させない。
    lib = {inherit hashUpdateManifest;};
  };
}

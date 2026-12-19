# 開発シェルと、その型検査が読む Node の型定義
{
  perSystem = {
    lib,
    pkgs,
    ...
  }: let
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
    packages.node-types = pkgs.runCommand "dotfiles-node-types" {} ''
      modules=$out/node_modules
      mkdir -p "$modules/@types/node" "$modules/undici-types"
      tar -xzf ${nodeTypes} --strip-components=1 -C "$modules/@types/node"
      tar -xzf ${undiciTypes} --strip-components=1 -C "$modules/undici-types"
    '';

    # `just check-static` が必要とするツールを全て揃える。CI の lint job は
    # `nix develop --command just check-static` でこのシェルを使うため、
    # ここが手元と CI の lint ツールチェーンの single source of truth になる。
    devShells.default = pkgs.mkShell {
      packages = with pkgs;
        [
          neovim # Plugin smoke tests
          nixd # Nix LSP
          just # Task runner
          git # just の _sh-files がファイル列挙に使う
          hk # Commit staging regression test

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
          perl # pstack-codex-seat と nono-agent-watch のテスト
          fzf # Feed watch regression tests
          fd # Path picker regression tests
          yq-go # Feed XML / OPML regression tests
          shellcheck # シェルスクリプト linter
          shfmt # シェルスクリプト formatter

          # Go (pkgs/agent-hooks)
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
          yamlfmt # YAML formatter
          zizmor # GitHub Actions セキュリティ linter
          jactionlint # GitHub Actions linter (actionlint fork)

          # Cross-cutting
          editorconfig-checker # EditorConfig 準拠チェッカー
          gitleaks # Secret detection and configuration smoke test
          vulnix # `just vulnix-scan` (CVE scan of the Home Manager profile)
          typos # タイポ検出
        ]
        ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [pkgs.util-linux]; # feed state tests (flock)
    };
  };
}

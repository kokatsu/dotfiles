let
  lib = import ./lib.nix;
  inherit (lib) mkBinaryRelease;
  # 実際に使う 3 環境のみ (x86_64-darwin は不使用)
  appleGnuPlatformMap = {
    "aarch64-darwin" = "aarch64-apple-darwin";
    "aarch64-linux" = "aarch64-unknown-linux-gnu";
    "x86_64-linux" = "x86_64-unknown-linux-gnu";
  };
in {
  # nixpkgs の更新から独立して、セキュリティ修正を含む最新 patch release を使用する。
  # Renovate: datasource=github-releases depName=apple/pkl
  pkl = mkBinaryRelease rec {
    pname = "pkl";
    version = "0.33.1";
    hashes = {
      "aarch64-darwin" = "sha256-b5Pd9lJKV3G9S2694RAQxt/ujjqJBv/rqo9S+KC6Frc=";
      "aarch64-linux" = "sha256-SnUgltqxPXQy4fCk8SGYM9+V4eNs4LjUJLDtss1UNvk=";
      "x86_64-linux" = "sha256-rLypu08xE50J4pXQPJ+yX3ft9adK9OdytWsy3G3BfEQ=";
    };
    platformMap = {
      "aarch64-darwin" = "macos-aarch64";
      "aarch64-linux" = "linux-aarch64";
      "x86_64-linux" = "linux-amd64";
    };
    url = platform: "https://github.com/apple/pkl/releases/download/${version}/pkl-${platform}";
    # agent-hooks の checkPhase が pkl を実行する。Linux の配布バイナリはシステムの
    # ELF ローダーと libz.so.1 を前提にしており、Nix のサンドボックスでは起動できない
    extraAttrs = _final: prev: {
      nativeBuildInputs = prev.lib.optionals prev.stdenv.hostPlatform.isLinux [prev.autoPatchelfHook];
      buildInputs = prev.lib.optionals prev.stdenv.hostPlatform.isLinux [prev.stdenv.cc.cc.lib prev.zlib];
    };
    meta = {
      description = "Configuration-as-code language with rich validation and tooling";
      homepage = "https://pkl-lang.org";
      license = "asl20";
    };
  };

  # Renovate: datasource=custom.claude-code depName=claude-code
  claude-code = mkBinaryRelease rec {
    pname = "claude-code";
    version = "2.1.353";
    # hash は Google の manifest.json (publisher 公開 checksum) から取得するため
    # artifact 自体の prefetch を省き、scripts/update-hashes.ts が変換する。
    hashSource = "manifest";
    hashes = {
      "aarch64-darwin" = "sha256-xLWWXdvFoEjwMOSk/8ev5XLIXeET7K8m8e0dvisSXeU=";
      "aarch64-linux" = "sha256-wKNRA2/DJa8WWUbqYX+AF2Q4i/okrfIR93j8vO+1t1w=";
      "x86_64-linux" = "sha256-bIu/QfaTYuhKtiv8JhzW0ZHejIwAT+TEqTd05MCN85k=";
    };
    platformMap = {
      "aarch64-darwin" = "darwin-arm64";
      "aarch64-linux" = "linux-arm64";
      "x86_64-linux" = "linux-x64";
    };
    url = platform: "https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/${version}/${platform}/claude";
    binName = "claude";
    meta = {
      description = "Claude Code - an agentic coding tool";
      homepage = "https://github.com/anthropics/claude-code";
      license = "unfree";
    };
  };

  # Renovate: datasource=github-releases depName=openai/codex
  codex = mkBinaryRelease rec {
    pname = "codex";
    version = "0.179.0";
    # hash は release の codex-package_SHA256SUMS (publisher 公開 checksum) から取得する
    # ため artifact 自体の prefetch を省き、scripts/update-hashes.ts が変換する。
    hashSource = "sha256sums";
    hashes = {
      "aarch64-darwin" = "sha256-9d2vfUYHnAEpyWp/M4qqRXINwB/wwnNUwhHnvu7MkzM=";
      "aarch64-linux" = "sha256-LgMSSnO9BeMy/KHYK+zNzcBYkOw2KfupGapARL7H0Xk=";
      "x86_64-linux" = "sha256-QVvdEVKZm21Uw2mG+48Lb88O1t/R/eq28xNyc88es88=";
    };
    platformMap = {
      "aarch64-darwin" = "aarch64-apple-darwin";
      "aarch64-linux" = "aarch64-unknown-linux-musl";
      "x86_64-linux" = "x86_64-unknown-linux-musl";
    };
    url = platform: "https://github.com/openai/codex/releases/download/rust-v${version}/codex-package-${platform}.tar.gz";
    format = "tar";
    extraAttrs = {
      sourceRoot = ".";
      installPhase = ''
        runHook preInstall
        mkdir -p "$out"
        cp -R bin codex-package.json codex-path "$out/"
        if [ -d codex-resources ]; then
          cp -R codex-resources "$out/"
        fi
        runHook postInstall
      '';
    };
    meta = {
      description = "OpenAI Codex CLI";
      homepage = "https://github.com/openai/codex";
      license = "asl20";
    };
  };

  # Renovate: datasource=github-releases depName=atusy/kakehashi
  kakehashi = mkBinaryRelease rec {
    pname = "kakehashi";
    version = "1.0.0";
    hashes = {
      "aarch64-darwin" = "sha256-RCHuPqtaIrO2f/6bQqMD5TNZuZUf3zGfjJWHw2uvSxc=";
      "aarch64-linux" = "sha256-xoUOspVDg4A4b3EcqFHtmnRzEOPmdz08YLNceU6brzQ=";
      "x86_64-linux" = "sha256-R9QLFm85h0QqnGJP+j1QU3t7e5SiOmfNZjhX8y2mPtA=";
    };
    platformMap = appleGnuPlatformMap;
    url = platform: "https://github.com/atusy/kakehashi/releases/download/v${version}/kakehashi-v${version}-${platform}.tar.gz";
    format = "tar";
    extraAttrs = _final: prev: {
      sourceRoot = ".";
      nativeBuildInputs = prev.lib.optionals prev.stdenv.hostPlatform.isLinux [prev.autoPatchelfHook];
      buildInputs = prev.lib.optionals prev.stdenv.hostPlatform.isLinux [prev.stdenv.cc.cc.lib];
    };
    meta = {
      description = "Tree-sitter Language Server for embedded languages";
      homepage = "https://github.com/atusy/kakehashi";
      license = "mit";
    };
  };

  # Renovate: datasource=github-releases depName=amalucelli/dffy
  dffy = mkBinaryRelease rec {
    pname = "dffy";
    version = "0.7.0";
    hashes = {
      "aarch64-darwin" = "sha256-ixUOHHzXPMEKRX/3fK0q/EZGUXuyXGmE7bd1kMSzVpc=";
      "aarch64-linux" = "sha256-ymGTtmKGx26IKREE6uIpL7ooi4LF0Sb6vkRMdVpVkIQ=";
      "x86_64-linux" = "sha256-yNJnmQbfGBnDIP7hCesltejRW6WaI2lQfbvXvg7jVys=";
    };
    platformMap = {
      "aarch64-darwin" = "darwin_arm64";
      "aarch64-linux" = "linux_arm64";
      "x86_64-linux" = "linux_amd64";
    };
    url = platform: "https://github.com/amalucelli/dffy/releases/download/v${version}/dffy_${platform}.tar.gz";
    format = "tar";
    extraAttrs = final: prev: {
      sourceRoot = ".";
      # dffy は PATH にあるレビュープラグインのコマンド (dffy pr) だけを補完に含める
      nativeBuildInputs = [prev.installShellFiles final.dffy-review-github] ++ prev.lib.optionals prev.stdenv.hostPlatform.isLinux [prev.autoPatchelfHook];
      # autoPatchelfHook の自動実行は postFixup なので、dffy を実行する前に明示的に呼ぶ
      postInstall =
        prev.lib.optionalString prev.stdenv.hostPlatform.isLinux ''
          autoPatchelf "$out"
        ''
        + ''
          "$out/bin/dffy" completions zsh > _dffy
          "$out/bin/dffy" man > dffy.1
          installShellCompletion --zsh _dffy
          installManPage dffy.1
          # Rex のアクションはバイナリに埋め込まれ、install でしか書き出せない
          REX_CONFIG="$PWD/rex/init.lua" "$out/bin/dffy" rex install
          install -Dm444 rex/plugins/dffy/init.lua "$out/share/dffy/rex.lua"
        '';
    };
    meta = {
      description = "Fast terminal diff viewer and code review tool for git";
      homepage = "https://github.com/amalucelli/dffy";
      license = "mit";
    };
  };

  # Renovate: datasource=github-releases depName=amalucelli/dffy
  dffy-render-markdown = mkBinaryRelease rec {
    pname = "dffy-render-markdown";
    version = "0.7.0";
    hashes = {
      "aarch64-darwin" = "sha256-hwCS5pYDEvWWATAIAMFfH2vLEXY+iVMR0yxryA/pc4U=";
      "aarch64-linux" = "sha256-xAvCm4FLTW3AwOAJpqvJ9smIlKAHoHjQexk5eZ3tCzc=";
      "x86_64-linux" = "sha256-yhaFkG+tndbSIURIILd0yulgflmv05N+Duk+htPnvUo=";
    };
    platformMap = {
      "aarch64-darwin" = "darwin_arm64";
      "aarch64-linux" = "linux_arm64";
      "x86_64-linux" = "linux_amd64";
    };
    url = platform: "https://github.com/amalucelli/dffy/releases/download/v${version}/dffy-render-markdown_${platform}.tar.gz";
    format = "tar";
    extraAttrs = _final: prev: {
      sourceRoot = ".";
      nativeBuildInputs = prev.lib.optionals prev.stdenv.hostPlatform.isLinux [prev.autoPatchelfHook];
    };
    meta = {
      description = "Markdown renderer plugin for dffy";
      homepage = "https://github.com/amalucelli/dffy";
      license = "mit";
    };
  };

  # Renovate: datasource=github-releases depName=amalucelli/dffy
  dffy-review-github = mkBinaryRelease rec {
    pname = "dffy-review-github";
    version = "0.7.0";
    hashes = {
      "aarch64-darwin" = "sha256-spQWHthdtg+AfCuVgXF4tV6LuyRd6YkWwEmVQL4iNyc=";
      "aarch64-linux" = "sha256-NCn+MNsVKeB9GpT6Ii9SWvMuQNYKSsjtH7u21sprPew=";
      "x86_64-linux" = "sha256-q8H1+K1zu8bARl/JGjYw0r6LyTKVh2tXK2X95NUotIE=";
    };
    platformMap = {
      "aarch64-darwin" = "darwin_arm64";
      "aarch64-linux" = "linux_arm64";
      "x86_64-linux" = "linux_amd64";
    };
    url = platform: "https://github.com/amalucelli/dffy/releases/download/v${version}/dffy-review-github_${platform}.tar.gz";
    format = "tar";
    extraAttrs = _final: prev: {
      sourceRoot = ".";
      nativeBuildInputs = prev.lib.optionals prev.stdenv.hostPlatform.isLinux [prev.autoPatchelfHook];
    };
    meta = {
      description = "GitHub pull request review plugin for dffy";
      homepage = "https://github.com/amalucelli/dffy";
      license = "mit";
    };
  };

  # Renovate: datasource=github-releases depName=github/gh-pr-artifact
  gh-pr-artifact = mkBinaryRelease rec {
    pname = "gh-pr-artifact";
    version = "0.5.1";
    hashes = {
      "aarch64-darwin" = "sha256-LXiiLtDXzlTPQUldyFGWrclknU8x7g2YVVKIrLsNEQ4=";
      "aarch64-linux" = "sha256-9LrzFZSYGt6usODavrYGOC/rFWl+4dvnLCnqMQUifSE=";
      "x86_64-linux" = "sha256-NtIwf7mR03Uutsh8z94ZESiOsg+qEGLP3F3BpimQ4SY=";
    };
    platformMap = {
      "aarch64-darwin" = "darwin-arm64";
      "aarch64-linux" = "linux-arm64";
      "x86_64-linux" = "linux-amd64";
    };
    url = platform: "https://github.com/github/gh-pr-artifact/releases/download/v${version}/${platform}";
    meta = {
      description = "GitHub CLI extension for pull request artifacts";
      homepage = "https://github.com/github/gh-pr-artifact";
      license = "mit";
    };
  };
}

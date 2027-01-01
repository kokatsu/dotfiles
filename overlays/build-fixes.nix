let
  inherit (import ./lib.nix) guardEqual;
  # unstable更新で回避策が無条件に残らないよう、対象versionが変わった時点で
  # 評価を止めて「削除・更新・継続」の判断を必須にする。
  guardVersion = name: expected: package:
    guardEqual name expected (package.version or "unknown");
  guardedOverride = name: expected: package: override:
    guardVersion name expected package (package.overrideAttrs override);
in {
  # HTML 変換は本体に組み込まれている。別途同梱される libhtml2md_bulletty.so は
  # rustc と LLVM を実行時依存に含めるため、実行ファイルだけを配布する。
  bulletty-bin = _final: prev: let
    inherit (prev) bulletty;
  in {
    bulletty-bin = guardVersion "bulletty" "0.3.0" bulletty (
      prev.runCommandLocal "bulletty-bin-${bulletty.version}" {
        inherit (bulletty) meta version;
        disallowedReferences = [bulletty];
      } ''
        install -Dm755 ${prev.lib.getExe bulletty} "$out/bin/bulletty"
      ''
    );
  };

  # nixpkgs の pkl-lsp は JDK 全体を実行時依存に含めるため、使うモジュールだけの JRE で動かす。
  pkl-lsp-jre = _final: prev: let
    inherit (prev) pkl-lsp;
    jdk = prev.jdk25_headless;
    jre = prev.jre25_minimal.override {
      inherit jdk;
      jdkOnBuild = jdk;
      # jdeps --multi-release 25 --ignore-missing-deps --print-module-deps の結果に jdk.zipfs を足したもの。
      # jdk.zipfs は jar や zip の中にある標準ライブラリとパッケージを読むのに要る。
      # 実行時に探されるので jdeps の結果には出ず、欠けても --version は成功する。
      modules = ["java.base" "java.desktop" "java.management" "java.naming" "java.sql" "jdk.zipfs"];
    };
  in {
    pkl-lsp = guardVersion "pkl-lsp" "0.9.0" pkl-lsp (prev.stdenv.mkDerivation {
      # gradle.fetchDeps が差し替え後の pname を見る。名前が変わると、元の pkl-lsp が
      # cache.nixos.org にあるものと別になり、ソースからビルドされる。
      inherit (pkl-lsp) pname version meta;
      nativeBuildInputs = [prev.makeBinaryWrapper];
      dontUnpack = true;
      installPhase = ''
        install -Dm644 ${pkl-lsp}/lib/pkl-lsp/pkl-lsp.jar -t $out/lib/pkl-lsp
        makeWrapper ${jre}/bin/java $out/bin/pkl-lsp --add-flags "-jar $out/lib/pkl-lsp/pkl-lsp.jar"
      '';
      doInstallCheck = true;
      nativeInstallCheckInputs = [prev.versionCheckHook];
      disallowedRequisites = [jdk];
    });
  };

  vulnix = _final: prev: {
    vulnix = guardedOverride "vulnix" "1.12.5" prev.vulnix (old: {
      patches =
        (old.patches or [])
        ++ [
          # __structuredAttrs のパッケージに当たっているパッチも読めるようにする。1.12.5 より新しいバージョンでは要らない。
          (prev.fetchpatch {
            url = "https://github.com/nix-community/vulnix/commit/3596c6974446200e7f30af0c0f60b021044d0192.patch";
            hash = "sha256-QZ5wc29OynxuUry8Ei2apWmoPVCyz8u3ASaI7KjE0Dg=";
          })
          # vulnix は派生名を NVD の製品名と照合するため、別名のパッケージは黙って検出から漏れる。
          ./patches/vulnix-product-names.patch
        ];
    });
  };

  # Use forked git-graph with:
  # - models read from ~/.config/git-graph on macOS too
  # - ANSI color wrapping fix (via forked gleisbau)
  # - --highlight-head to style the HEAD commit hash (via forked gleisbau)
  git-graph-fork = _final: prev: let
    forkedSrc = prev.fetchFromGitHub {
      owner = "kokatsu";
      repo = "git-graph";
      # branch: feat/highlight-head-cli-v0.10.0
      rev = "a4353a22a782b2b366e1dd6112de3a9037921dc5";
      hash = "sha256-WcVOiAgoYx8YPlWWqIQBok2RiU4b2/XfaJVkn0nFTwM=";
    };
  in {
    git-graph = guardedOverride "git-graph" "0.10.0" prev.git-graph (old: {
      src = forkedSrc;
      cargoDeps = prev.rustPlatform.fetchCargoVendor {
        inherit (old) pname;
        version = "fork";
        src = forkedSrc;
        hash = "sha256-14dzLfB37oMIElEz6CJDfL/h3Yx/1nMeLsH7IBvyvCE=";
      };
    });
  };

  # Linux ARM の install は CA 証明書を読む前に非対応として終了するため、証明書のエラーを期待するテストが通らない。
  # 0.45.1 は Linux ARM の Chrome に対応しているので要らない。
  agent-browser = _final: prev: let
    inherit (prev) agent-browser;
  in {
    agent-browser = guardVersion "agent-browser" "0.45.0" agent-browser (
      if prev.stdenv.hostPlatform.system == "aarch64-linux"
      then
        agent-browser.overrideAttrs (old: {
          checkFlags = (old.checkFlags or []) ++ ["--skip=install_rejects_an_invalid_explicit_ca_before_network_or_daemon"];
        })
      else agent-browser
    );
  };

  # devcontainer が呼び出すのは docker コマンドだけなので、エンジン (dockerd と containerd) は含めない。
  devcontainer-docker-client = _final: prev: {
    devcontainer = prev.devcontainer.override {docker = prev.docker-client;};
  };

  # devcontainer exec の PTY 入力では、UTF-8 の途中で Node.js の data イベントが分かれる。
  devcontainer-pty = _final: prev: {
    devcontainer = guardedOverride "devcontainer" "0.93.0" prev.devcontainer (old: {
      postPatch =
        (old.postPatch or "")
        + ''
          substituteInPlace src/spec-common/injectHeadless.ts \
            --replace-fail \
              'const listener = (data: Buffer): void => p.write!(data.toString());' \
              $'const decoder = new StringDecoder();\n\t\t\tconst listener = (data: Buffer): void => p.write!(decoder.write(data));' \
            --replace-fail \
              'cmdOutput += chunk;' \
              "if (print !== 'continuous') { cmdOutput += chunk; }"
        '';
    });
  };
}

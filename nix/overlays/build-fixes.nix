let
  inherit (import ./lib.nix) guardEqual;
  # unstable更新で回避策が無条件に残らないよう、対象versionが変わった時点で
  # 評価を止めて「削除・更新・継続」の判断を必須にする。
  guardVersion = name: expected: package:
    guardEqual name expected (package.version or "unknown");
  guardedOverride = name: expected: package: override:
    guardVersion name expected package (package.overrideAttrs override);
in {
  # Use forked git-graph with:
  # - models read from ~/.config/git-graph on macOS too
  # - ANSI color wrapping fix (via forked gleisbau)
  # - --highlight-head to style the HEAD commit hash (via forked gleisbau)
  git-graph-fork = _final: prev: let
    forkedSrc = prev.fetchFromGitHub {
      owner = "kokatsu";
      repo = "git-graph";
      # branch: feat/highlight-head-cli-v0.9.1
      rev = "0923601fefd2584cbf0930b855623129d843c3c9";
      hash = "sha256-8+rEx21Qr72mKwL75ChTTuAMNUkCkAi6cLZ+xJZRG2U=";
    };
  in {
    git-graph = guardedOverride "git-graph" "0.9.0" prev.git-graph (old: {
      version = "0.9.1";
      src = forkedSrc;
      cargoDeps = prev.rustPlatform.fetchCargoVendor {
        inherit (old) pname;
        version = "fork";
        src = forkedSrc;
        hash = "sha256-4oo2Dwu+o+uYC27ydiZVX3qr8r8QxmxS0HEfdnqNOX0=";
      };
    });
  };

  # devcontainer exec の PTY 入力では、UTF-8 の途中で Node.js の data イベントが分かれる。
  devcontainer-utf8 = _final: prev: {
    devcontainer = guardedOverride "devcontainer" "0.91.0" prev.devcontainer (old: {
      postPatch =
        (old.postPatch or "")
        + ''
          substituteInPlace src/spec-common/injectHeadless.ts \
            --replace-fail \
              'const listener = (data: Buffer): void => p.write!(data.toString());' \
              $'const decoder = new StringDecoder();\n\t\t\tconst listener = (data: Buffer): void => p.write!(decoder.write(data));'
        '';
    });
  };

  # cargo-setup-hook が LIBGIT2_NO_VENDOR などを export し、vendored な C ライブラリを
  # 使えなくなった。上流の修正 (nixpkgs#586174, #585457) は version を変えないので、
  # 依存が既に入っているかで guard する。
  fff-nvim-libgit2 = _final: prev: let
    plugin = prev.vimPlugins.fff-nvim;
    fixedLib = plugin.fff-nvim-lib.overrideAttrs (old: {
      buildInputs = old.buildInputs ++ [prev.libgit2];
    });
    libgit2State =
      if builtins.elem prev.libgit2 plugin.fff-nvim-lib.buildInputs
      then "present"
      else "missing";
  in {
    vimPlugins = prev.vimPlugins.extend (_: _: {
      fff-nvim = guardEqual "fff-nvim libgit2" "missing" libgit2State (plugin.overrideAttrs (old: {
        postPatch = ''
          substituteInPlace lua/fff/download.lua \
            --replace-fail \
              "return plugin_dir .. '/../target/release'" \
              "return '${fixedLib}/lib'"
        '';
        passthru = old.passthru // {fff-nvim-lib = fixedLib;};
      }));
    });
  };
}

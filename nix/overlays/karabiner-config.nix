{
  karabiner-config = _final: prev: let
    source = prev.lib.fileset.toSource {
      root = ../..;
      fileset = prev.lib.fileset.unions [
        ../../package.json
        ../../package-lock.json
        ../../karabiner-config/karabiner.ts
      ];
    };
    stub = ''{"profiles":[{"name":"Default","selected":true}]}'';
    run = "node karabiner-config/karabiner.ts";
  in {
    karabiner-config = prev.buildNpmPackage {
      pname = "karabiner-config";
      version = "1";
      src = source;
      nodejs = prev.nodejs_24;
      npmDeps = prev.importNpmLock {npmRoot = ../..;};
      npmConfigHook = prev.importNpmLock.npmConfigHook;
      npmFlags = ["--omit=dev"];
      nativeBuildInputs = [prev.jq];
      doCheck = true;
      checkPhase = ''
        runHook preCheck
        bash ${../../tests/test-karabiner-profile.sh} "$PWD/profile.json" ${../../scripts/apply-karabiner-profile.sh}
        # --dry-run は karabiner.json を書き換えない
        echo '${stub}' > "$HOME/.config/karabiner/karabiner.json"
        ${run} --dry-run > /dev/null
        echo '${stub}' | cmp - "$HOME/.config/karabiner/karabiner.json"
        runHook postCheck
      '';
      buildPhase = ''
        runHook preBuild
        export HOME=$TMPDIR/home
        mkdir -p "$HOME/.config/karabiner"
        echo '${stub}' > "$HOME/.config/karabiner/karabiner.json"
        ${run}
        jq '.profiles[0] | del(.name, .selected)' "$HOME/.config/karabiner/karabiner.json" > profile.json
        runHook postBuild
      '';
      installPhase = ''
        runHook preInstall
        mkdir -p "$out"
        cp profile.json "$out/"
        runHook postInstall
      '';
      meta = {
        description = "Generated Default profile modifications for Karabiner";
        license = prev.lib.licenses.mit;
        platforms = prev.lib.platforms.unix;
      };
    };
  };
}

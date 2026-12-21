let
  npmInstallFlags = builtins.fromJSON (builtins.readFile ./npm-locks/install-flags.json);
in {
  # Renovate: datasource=npm depName=@ff-labs/pi-fff
  pi-fff = _final: prev: let
    version = "0.12.0";
  in {
    pi-fff = prev.buildNpmPackage {
      pname = "pi-fff";
      inherit version;

      src = ./npm-locks/pi-fff;
      npmDepsHash = "sha256-jd5OuK3QjUWqsIXkgIiDrH/V40fC8jx0s2MGmpaylTw=";
      # Pi の SDK は拡張ローダーが提供する。
      npmFlags = npmInstallFlags.pi-fff;
      dontNpmBuild = true;

      installPhase = ''
        runHook preInstall
        mkdir -p "$out"
        cp -r package.json node_modules "$out/"
        runHook postInstall
      '';
    };
  };
}

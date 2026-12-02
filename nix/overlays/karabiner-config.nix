{
  karabiner-config = _final: prev: let
    profile = (prev.formats.json {}).generate "karabiner-profile.json" (import ../../karabiner-config/profile.nix);
  in {
    karabiner-config =
      prev.runCommand "karabiner-config" {
        nativeBuildInputs = [prev.jq];
        meta = {
          description = "Generated Default profile modifications for Karabiner";
          license = prev.lib.licenses.mit;
          platforms = prev.lib.platforms.unix;
        };
      } ''
        mkdir -p "$out"
        cp ${profile} "$out/profile.json"
        bash ${../../tests/test-karabiner-profile.sh} "$out/profile.json" ${../../scripts/apply-karabiner-profile.sh}
      '';
  };
}

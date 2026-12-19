{lib, ...}: let
  src = ../../../config/terminal/scripts;
in {
  # Herdr と Rex のキー、WezTerm、Yazi から呼ぶ共通スクリプト。
  # 端末ごとのスクリプトは ../../terminal/scripts/lib.sh として読むので、配置先の階層をリポジトリと揃える
  home.file =
    lib.mapAttrs' (name: _:
      lib.nameValuePair ".config/terminal/scripts/${name}" {
        source = src + "/${name}";
        executable = true;
      })
    (lib.filterAttrs
      (name: type: type == "regular" && lib.hasSuffix ".sh" name)
      (builtins.readDir src));
}

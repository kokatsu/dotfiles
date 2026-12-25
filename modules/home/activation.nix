{
  pkgs,
  lib,
  dotfilesDir,
  isWSL,
  username,
  ...
}: {
  home.activation = {
    # WSL のログインがタイムアウトしてもユーザー用の systemd を起動する。
    # /non-systemd では logind がセッションの所有者を特定できないため、ユーザー名を明示する
    enableLinger = lib.mkIf isWSL (lib.hm.dag.entryAfter ["writeBoundary"]
      # bash
      ''
        $DRY_RUN_CMD ${pkgs.systemd}/bin/loginctl enable-linger ${username}
      '');

    # WSL2 で不要な PulseAudio サービスをマスク
    maskPulseAudio = lib.mkIf isWSL (lib.hm.dag.entryAfter ["writeBoundary"]
      # bash
      ''
        $DRY_RUN_CMD ${pkgs.systemd}/bin/systemctl --user mask --now pulseaudio.service pulseaudio.socket 2>/dev/null || true
      '');

    # メディアファイル (背景画像、ロゴ) をコピー (git管理外)
    setupAssets =
      lib.hm.dag.entryAfter ["linkGeneration"]
      # bash
      ''
        SOURCE="${dotfilesDir}/config/assets"
        TARGET="$HOME/.config/assets"
        if [ -d "$SOURCE" ]; then
          $DRY_RUN_CMD mkdir -p "$TARGET/backgrounds" "$TARGET/logos"
          for subdir in backgrounds logos; do
            if [ -d "$SOURCE/$subdir" ]; then
              $DRY_RUN_CMD cp -r "$SOURCE/$subdir/"* "$TARGET/$subdir/" 2>/dev/null || true
            fi
          done
        fi
      '';
  };
}

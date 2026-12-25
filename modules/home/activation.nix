{
  pkgs,
  lib,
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
  };
}

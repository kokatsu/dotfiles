{
  pkgs,
  lib,
  isWSL,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;

  watches = {
    disk-watch = {
      subject = "Check disk usage";
      purpose = "for the WezTerm status bar";
    };
    feed-watch = {
      subject = "Check Atom and RSS feeds";
      purpose = "for the WezTerm status bar";
      timeout = "10min";
    };
    status-watch = {
      subject = "Check Claude, OpenAI, and GitHub status";
      purpose = "for the WezTerm status bar";
    };
  };

  # systemd unit と launchd agent で同じ入口を共有する。どちらのスケジューラも
  # ログインシェルの PATH を継承しないが、依存は各パッケージの runtimeInputs が持つ
  checkCommand = name: "${pkgs.${name}}/bin/${name}";
in
  lib.mkMerge [
    (lib.mkIf isWSL {
      systemd.user.services =
        lib.mapAttrs (name: w: {
          Unit.Description = "${w.subject} ${w.purpose}";
          Service = {
            Type = "oneshot";
            # oneshot の既定は無制限で、1 回が固まると timer は次を始めない
            TimeoutStartSec = w.timeout or "2min";
            ExecStart = "${checkCommand name} check";
          };
        })
        watches;

      systemd.user.timers =
        lib.mapAttrs (_: w: {
          Unit.Description = "${w.subject} every 5 minutes";
          Timer = {
            OnCalendar = "*:0/5";
            Persistent = true;
          };
          Install.WantedBy = ["timers.target"];
        })
        watches;
    })

    (lib.mkIf isDarwin {
      launchd.agents.status-watch = {
        enable = true;
        config = {
          ProgramArguments = [(checkCommand "status-watch") "check"];
          # StartInterval はスリープ中の発火をそのまま落とす (launchd.plist(5))。
          # StartCalendarInterval なら取りこぼした分が起床時に 1 回へ集約されるので、
          # WSL 側の OnCalendar = *:0/5 + Persistent = true に挙動が近い
          StartCalendarInterval = map (minute: {Minute = minute;}) [0 5 10 15 20 25 30 35 40 45 50 55];
          RunAtLoad = true;
          ProcessType = "Background";
        };
      };
    })
  ]

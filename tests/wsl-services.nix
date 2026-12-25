{
  pkgs,
  config,
  plainConfig,
}: let
  inherit (pkgs) lib;
  # 各 watch が PATH から呼ぶ外部コマンド。パッケージの runtimeInputs が揃えているかを、
  # スケジューラと同じくログインシェルの PATH なしで見る
  commands = {
    disk-watch = "awk date df jq mkdir mktemp mv rm status-dir tr uname";
    feed-watch = "cat curl dirname flock gh jq mkdir mktemp mv node readlink rm sleep status-dir tr uname yq";
    status-watch = "curl date jq mkdir mktemp mv rm status-dir tr uname";
  };
  checkWatch = name: requiredCommands: let
    service = config.systemd.user.services.${name};
    command = lib.head service.Service.ExecStart;
    executable = lib.head (lib.splitString " " command);
    unit = config.xdg.configFile."systemd/user/${name}.service".source;
    timer = config.xdg.configFile."systemd/user/${name}.timer".source;
    inherit (config.systemd.user.timers.${name}.Timer) OnCalendar;
  in
    assert lib.length service.Service.ExecStart == 1;
    assert command == "${executable} check"; ''
      grep -Fx 'Type=oneshot' ${unit}
      grep '^TimeoutStartSec=[1-9]' ${unit}
      grep -Fx 'ExecStart=${command}' ${unit}
      grep -Fx 'OnCalendar=${OnCalendar}' ${timer}
      grep -Fx 'Persistent=true' ${timer}
      grep -Fx 'WantedBy=timers.target' ${timer}
      path=$(sed -n 's/^export PATH="\(.*\):\$PATH"$/\1/p' ${executable})
      for required in ${requiredCommands}; do
        env -i PATH="$path" ${pkgs.bash}/bin/bash -c 'command -v "$1" >/dev/null' - "$required" ||
          { echo "${name}: $required is not on its PATH" >&2; exit 1; }
      done
    '';
in
  assert lib.assertMsg
  (lib.all (name: !(builtins.hasAttr name plainConfig.systemd.user.services)) (builtins.attrNames commands ++ ["claude-otel" "devcontainer-transcripts"]))
  "WSL services must not be enabled on ordinary Linux";
  assert lib.assertMsg
  (config.home.sessionVariables.CLAUDE_CODE_ENABLE_TELEMETRY
    == "1"
    && !(plainConfig.home.sessionVariables ? CLAUDE_CODE_ENABLE_TELEMETRY)
    && !(plainConfig.home.sessionVariables ? OTEL_EXPORTER_OTLP_LOGS_ENDPOINT))
  "Claude telemetry must follow the local receiver";
    pkgs.runCommand "wsl-services-check" {} ''
      ${lib.concatStringsSep "\n" (lib.mapAttrsToList checkWatch commands)}
      grep -Fx 'TimeoutStartSec=10min' ${config.xdg.configFile."systemd/user/feed-watch.service".source}
      # PATH を見るだけでは、パッケージが実行に使う Bash の違いを取りこぼすので実際に走らせる
      mkdir -p feeds feed-status
      cp ${./fixtures/feed.xml} feed.xml
      printf '<opml version="2.0"><body><outline text="Demo" xmlUrl="file://%s/feed.xml"/></body></opml>' "$PWD" >feeds/feeds.opml
      env -i HOME="$PWD" FEED_WATCH_OPML_DIR="$PWD/feeds" FEED_WATCH_STATUS_DIR="$PWD/feed-status" \
        ${lib.head (lib.splitString " " (lib.head config.systemd.user.services.feed-watch.Service.ExecStart))} check
      ${pkgs.jq}/bin/jq -e '.feeds.Demo.last_seen_id == "urn:demo:1"' feed-status/status.json
      grep -Fx 'OnCalendar=minutely' ${config.xdg.configFile."systemd/user/devcontainer-transcripts.timer".source}
      grep -Fx 'Restart=always' ${config.xdg.configFile."systemd/user/claude-otel.service".source}
      grep -Fx 'WantedBy=default.target' ${config.xdg.configFile."systemd/user/claude-otel.service".source}
      set -- ${lib.head config.systemd.user.services.claude-otel.Service.ExecStart}
      mkdir -p tests modules/home/services/claude-otel
      cp ${../tests/test-claude-otel.ts} tests/test-claude-otel.ts
      ln -s "$2" modules/home/services/claude-otel/claude-otel.ts
      "$1" --test tests/test-claude-otel.ts
      touch "$out"
    ''

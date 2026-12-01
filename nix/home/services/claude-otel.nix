{
  config,
  pkgs,
  lib,
  isWSL,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
  stateDir = "${config.home.homeDirectory}/.local/state/claude-otel";
  port = 4318;

  cmd = [(lib.getExe pkgs.nodejs_24) "${../../../scripts/claude-otel.ts}" stateDir (toString port)];
in
  lib.mkMerge [
    {
      # settings.json の env は claude -p --setting-sources project で読まれないので、
      # シェルの環境変数で渡す
      home.sessionVariables = lib.mkIf (isDarwin || isWSL) {
        CLAUDE_CODE_ENABLE_TELEMETRY = "1";
        OTEL_LOGS_EXPORTER = "otlp";
        OTEL_EXPORTER_OTLP_LOGS_PROTOCOL = "http/json";
        OTEL_EXPORTER_OTLP_LOGS_ENDPOINT = "http://127.0.0.1:${toString port}/v1/logs";
      };
    }
    (lib.mkIf isDarwin {
      launchd.agents.claude-otel = {
        enable = true;
        config = {
          ProgramArguments = cmd;
          RunAtLoad = true;
          KeepAlive = true;
          ProcessType = "Background";
          StandardErrorPath = "${stateDir}/recv.err.log";
        };
      };
    })
    (lib.mkIf isWSL {
      systemd.user.services.claude-otel = {
        Unit.Description = "Receive Claude Code OTel API logs";
        Service = {
          ExecStart = lib.escapeShellArgs cmd;
          Restart = "always";
        };
        Install.WantedBy = ["default.target"];
      };
    })
  ]

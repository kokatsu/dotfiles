{
  pkgs,
  lib,
  config,
  inputs,
  isDevcontainer,
  ...
}: let
  palette = config.tokyonightLib.palettes.${config.tokyonight.style};
  mkConfig = (pkgs.formats.toml {}).generate "codex-config.toml";
  settings = {
    approval_policy = "on-request";
    check_for_update_on_startup = false;
    file_opener = "none";
    model = "gpt-6.2-sol";
    model_reasoning_effort = "medium";
    model_verbosity = "low";
    plan_mode_reasoning_effort = "xhigh";
    project_doc_fallback_filenames = [
      "CLAUDE.md"
    ];
    sandbox_mode = "workspace-write";
    web_search = "cached";
    features = {
      daemon_auto_start = false;
      hooks = true;
      memories = true;
      tui_extensions_statusline = true;
      tui_workspace = true;
    };
    history = {
      max_bytes = 104857600;
    };
    marketplaces.cursor-plugins = {
      source_type = "local";
      source = "${inputs.cursor-plugins}";
    };
    mcp_servers = {
      dotfiles-statusline = {
        command = lib.getExe pkgs.nodejs_24;
        args = [
          "${../../../scripts/codex-statusline.ts}"
          (lib.getExe pkgs.git)
          (lib.getExe pkgs.gh)
        ];
        env = {
          CODEX_STATUSLINE_COLORS = builtins.toJSON {
            model-with-reasoning = palette.blue.hex;
            current-dir = palette.teal.hex;
            git-branch = palette.magenta.hex;
            pull-request-number = palette.cyan.hex;
            branch-changes = palette.fg_dark.hex;
            branch-additions = palette.green.hex;
            branch-deletions = palette.red.hex;
            context-window-size = palette.fg_dark.hex;
            codex-version = palette.fg_dark.hex;
          };
          XDG_CACHE_HOME = config.xdg.cacheHome;
        };
      };
      openaiDeveloperDocs = {
        url = "https://developers.openai.com/mcp";
      };
    };
    memories = {
      disable_on_external_context = true;
    };
    plugins."pstack@cursor-plugins".enabled = true;
    sandbox_workspace_write = {
      network_access = false;
      writable_roots = ["${config.xdg.dataHome}/Trash"];
    };
    shell_environment_policy = {
      ignore_default_excludes = false;
    };
    tools = {
      web_search = {
        context_size = "medium";
        location = {
          country = "JP";
          timezone = "Asia/Tokyo";
        };
      };
    };
    tui = {
      # themes/ の .tmTheme をファイル名で選ぶ (下の codexThemes)
      theme = "tokyonight-${config.tokyonight.style}";
      collapse_turn_details = true;
      copy_on_select_clear_selection = true;
      disable_paste_burst = true;
      notifications = true;
      notification_condition = "always";
      resume_cwd = "session";
      terminal_title = [
        "thread"
      ];
      status_line = [
        "model-with-reasoning"
        "context-used"
        "weekly-limit"
        "context-window-size"
        "branch-changes"
        "current-dir"
        "git-branch"
        "pull-request-number"
        "codex-version"
      ];
      status_line_provider = {
        server = "dotfiles-statusline";
        tool = "statusline";
      };
      keymap.global = {
        open_transcript = "ctrl-o";
        copy = [];
        toggle_fast_mode = "alt-o";
      };
    };
  };

  # nono-agent は会話やログイン情報を分けるため、専用の CODEX_HOME を使う。
  # 隔離の中から書けるディレクトリで、外から plugin add を実行しないため plugin は外す
  codexConfigs =
    {"${config.xdg.configHome}/codex" = mkConfig settings;}
    // lib.optionalAttrs (!isDevcontainer) {
      "${config.xdg.dataHome}/nono-agent/codex" = mkConfig (removeAttrs settings ["marketplaces" "plugins"]);
    };
  codexThemes = lib.mapAttrs' (dir: _:
    lib.nameValuePair "${dir}/themes/tokyonight-${config.tokyonight.style}.tmTheme" {
      source = config.tokyonightLib.tmTheme config.tokyonight.style;
    })
  codexConfigs;
in {
  home = {
    packages = [
      (lib.hiPrio (pkgs.writeShellScriptBin "codex" ''
        export CODEX_HOME=''${CODEX_HOME:-${config.xdg.configHome}/codex}
        exec ${pkgs.bash}/bin/bash ${../../../scripts/codex-launch.sh} ${lib.getExe pkgs.codex} "$@"
      ''))
    ];
    file =
      codexThemes
      // {
        ".config/codex/AGENTS.md".source = import ../agent-instructions.nix {inherit lib pkgs;} "codex-AGENTS.md" {
          title = ''
            # Codex Configuration

          '';
          memory = ''
            ## Memory

            When saving memories or context to files, write in English regardless of the
            conversation language. Follow the session's rules for when saving is allowed.

          '';
          afterEnvironment = "";
          testingHeading = ''
            ## Testing and delegation

          '';
          afterTesting = ''
            When subagent delegation is authorized, use it for independent work that
            benefits from parallel execution. Give each agent a bounded task and integrate
            its results before reporting completion. Keep simple edits with one agent.

            ## pstack

            When a `pstack:` skill tells you to read the Claude Code adapter, read
            `$CODEX_HOME/pstack-adapter.md` instead and follow its mappings.

          '';
        };
        # plugin add はキャッシュを plugin.json の version の名前で作る
        ".config/codex/pstack-adapter.md".text =
          builtins.replaceStrings ["@pstackRoot@"] [
            "${config.xdg.configHome}/codex/plugins/cache/cursor-plugins/pstack/${(lib.importJSON "${inputs.cursor-plugins}/pstack/plugin.json").version}/"
          ]
          (builtins.readFile ../../../.config/codex/pstack-adapter.md);

        # built-in skills (.system) を残すため、共有するskillだけを個別にリンクする。
        ".config/codex/skills/browser-research".source = ../../../.config/codex/skills/browser-research;
        ".config/codex/skills/herdr-peer".source = ../../../.config/codex/skills/herdr-peer;

        ".config/codex/hooks.json" = {
          # Codex は中身や並びの変わったフックを承認されるまで実行しない。対話モードは起動時に
          # 承認を求めるが、codex exec には承認の手順が無い。
          onChange = ''
            warnEcho "Codex の hooks.json が変更されました。対話モードで Codex を起動し、フックを承認してください。承認が済むまで、codex exec（pstack・herdr-peer を含む）では agent-guard が実行されない可能性があります。"
          '';
          text = let
            # herdr.nix が配置する共有フック (Claude Code 側と同じ実装)。
            reportSession = [
              {
                hooks = [
                  {
                    command = "bash '${config.xdg.configHome}/herdr/hooks/report-agent-session.sh' session codex";
                    timeout = 10;
                    type = "command";
                  }
                ];
              }
            ];
            guard = {
              # Codex が stderr を拒否理由としてモデルに渡すのは exit 2 のときだけ。
              command = "test -x '${config.home.profileDirectory}/bin/agent-guard' || { echo 'agent-guard not found; run home-manager switch' >&2; exit 2; }; exec '${config.home.profileDirectory}/bin/agent-guard' codex";
              onFailure = "block";
              type = "command";
            };
          in
            builtins.toJSON {
              hooks = {
                PostToolUse = [
                  {
                    matcher = "^apply_patch$";
                    hooks = [
                      {
                        command = "bash '${config.xdg.configHome}/ai-writing/check-ai-writing.sh'";
                        timeout = 15;
                        type = "command";
                      }
                    ];
                  }
                ];
                # apply_patch を Bash の matcher に足さず後ろに別の組で置くのは、承認済みの
                # Bash 側の組を変えないため。変えると承認し直すまで Bash のガードが止まる。
                PreToolUse = [
                  {
                    matcher = "^Bash$";
                    hooks = [guard];
                  }
                  {
                    matcher = "^apply_patch$";
                    hooks = [guard];
                  }
                ];
                # 別の組にして、承認済みの報告フックの組を変えない。
                # nono-agent と dc-agent が記録先を渡し、終了後に再開コマンドを出す。
                # サブエージェントのセッションも記録されるので、読む側が選び直す
                SessionStart =
                  reportSession
                  ++ [
                    {
                      hooks = [
                        {
                          command = ''test -z "''${DOTFILES_CODEX_SESSION_REF:-}" || jq -r 'select((.hook_event_name // "SessionStart") == "SessionStart") | .transcript_path | strings | select(startswith("/"))' >>"$DOTFILES_CODEX_SESSION_REF"'';
                          timeout = 5;
                          type = "command";
                        }
                      ];
                    }
                  ];
              };
            };
        };
      };

    # git管理の設定とCodex自身が書き戻すローカル状態をマージする。
    activation.mergeCodexConfig =
      lib.hm.dag.entryAfter ["linkGeneration"]
      # bash
      ''
        mergeCodexConfig() {
          CODEX_DIR=$1
          BASE=$2
          TARGET="$CODEX_DIR/config.toml"
          if [ -n "$DRY_RUN_CMD" ]; then
            echo "Merging Codex config into $TARGET"
            return
          fi
          mkdir -p "$CODEX_DIR/rules"
          # nono-agent の中の Codex は CODEX_DIR に書け、ここと並行して中身を差し替えられる。
          # 一時ファイルは書けない親に作り、config.toml は O_NOFOLLOW で一度だけ開き、
          # mv -T で symlink を辿らずに置き換える。ハードリンクは Landlock が EXDEV で拒否する
          TMP=$(${pkgs.coreutils}/bin/mktemp "$(dirname "$CODEX_DIR")/.codex-config.toml.XXXXXX")
          cat "$BASE" > "$TMP"
          if [ ! -L "$TARGET" ] && [ -f "$TARGET" ]; then
            # セクション順に依存せず、Codexが管理するローカル状態だけを抽出する。
            LOCAL_STATE=$(set -o pipefail
              ${pkgs.coreutils}/bin/dd if="$TARGET" iflag=nofollow,nonblock status=none | ${pkgs.gawk}/bin/awk '
                /^\[\[?/ {
                  keep = 0
                  if ($0 ~ /^\[\[?projects(\.|\])/) keep = 1
                  if ($0 ~ /^\[\[?tui\.model_availability_nux\]\]?$/) keep = 1
                  if ($0 ~ /^\[\[?notice(\.|\])/) keep = 1
                  if ($0 ~ /^\[\[?hooks\.state(\.|\])/) keep = 1
                }
                keep { print }
              ') || { rm -f "$TMP"; return 1; }
            [ -z "$LOCAL_STATE" ] || printf '\n%s\n' "$LOCAL_STATE" >> "$TMP"
          fi
          chmod 600 "$TMP"
          ${pkgs.coreutils}/bin/mv -fT "$TMP" "$TARGET"

          # rules は途中のディレクトリなので mv -T でも symlink を辿る。
          # 実体を確かめたディレクトリに移って相対パスで置き換え、後の差し替えに影響されないようにする
          RULES_TMP=$(${pkgs.coreutils}/bin/mktemp "$(dirname "$CODEX_DIR")/.codex-managed.rules.XXXXXX")
          cat "${../../../.config/codex/rules/managed.rules}" > "$RULES_TMP"
          chmod 644 "$RULES_TMP"
          (cd -P "$CODEX_DIR/rules" && [ "$(pwd -P)" = "$(cd -P "$CODEX_DIR" && pwd -P)/rules" ] &&
            ${pkgs.coreutils}/bin/mv -fT "$RULES_TMP" managed.rules) || {
            rm -f "$RULES_TMP"
            echo "mergeCodexConfig: $CODEX_DIR/rules is not a real directory" >&2
            return 1
          }
        }
        ${lib.concatLines (lib.mapAttrsToList (dir: base: ''mergeCodexConfig ${lib.escapeShellArgs [dir base]}'') codexConfigs)}
        CODEX_DIR="${config.xdg.configHome}/codex"
        # config.toml の [plugins.*] は有効化の宣言だけで、Codex が読むのは
        # plugin add が作る plugins/cache 側のコピー。
        # 毎回は実行しない: 実行中の codex プロセスを herdr がエージェントと判定し、
        # サイドバーに一瞬 Codex が出るため。plugin add は pstack/ を丸ごと作り直すので、
        # スタンプは Codex が読むキャッシュの外に置く。
        PSTACK_CACHE="$CODEX_DIR/plugins/cache/cursor-plugins/pstack"
        PSTACK_STAMP="$CODEX_DIR/.hm-pstack-source"
        if [ ! -d "$PSTACK_CACHE" ] || [ "$(cat "$PSTACK_STAMP" 2>/dev/null)" != "${inputs.cursor-plugins}" ]; then
          $DRY_RUN_CMD env CODEX_HOME="$CODEX_DIR" ${lib.getExe pkgs.codex} plugin add pstack@cursor-plugins >/dev/null
          if [ -z "$DRY_RUN_CMD" ]; then
            echo "${inputs.cursor-plugins}" > "$PSTACK_STAMP"
          fi
        fi
      '';
  };
}

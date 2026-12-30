{
  config,
  pkgs,
  lib,
  dotfilesDir,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isLinux isDarwin;
  # リポジトリの settings.json を宣言の元にし、Nix でしか決まらない値を足す
  settings = lib.recursiveUpdate (lib.importJSON ../../../config/claude/settings.json) {
    env = {
      CLAUDE_CODE_SHELL = lib.getExe pkgs.bashInteractive;
      # どのコマンドの前にも実行される。コマンドに `<` があると Claude Code は標準入力を閉じない
      # ソケットにするので、パスなしの rg のように標準入力を読むコマンドが制限時間まで止まる
      CLAUDE_ENV_FILE = "${pkgs.writeText "claude-code-env.sh" (''
          exec </dev/null
        ''
        # sandbox は fsmonitor のソケットも塞ぎ、git が実行のたびにエラーを出す
        + lib.optionalString isDarwin ''
          export GIT_CONFIG_COUNT=$((''${GIT_CONFIG_COUNT:-0} + 1))
          export "GIT_CONFIG_KEY_$((GIT_CONFIG_COUNT - 1))=core.fsmonitor" "GIT_CONFIG_VALUE_$((GIT_CONFIG_COUNT - 1))=false"
        '')}";
    };
    # Linux では socat も要り、足りないと failIfUnavailable で起動しなくなる
    sandbox = lib.optionalAttrs isDarwin {
      enabled = true;
      failIfUnavailable = true;
      # agent-guard が rm の代わりに使わせる gomi の移動先
      filesystem.allowWrite = ["~/.local/share/Trash"];
    };
  };
in {
  _module.args.claudeSettings = settings;

  systemd.user.slices = lib.mkIf isLinux {
    claude = {
      Unit.Description = "Claude Code sessions";
      Slice.MemoryMax = "16G";
    };
  };

  xdg.dataFile = {
    # mergeClaudeSettings が読む宣言
    "claude-settings/settings.json".text = builtins.toJSON settings;
  };

  home = {
    # swap=0 の WSL では子プロセス 1 つの暴走が VM ごと落とす。全セッションを 1 つの slice に
    # まとめて上限を掛け、超過時はカーネルが slice 内の最大プロセスだけを OOM kill する。
    # OOMPolicy の既定 (stop) だと scope ごと止まり claude 本体も巻き添えになる
    packages = lib.optionals isLinux [
      (lib.hiPrio (pkgs.writeShellScriptBin "claude" ''
        PATH=${pkgs.wl-clipboard}/bin:$PATH exec systemd-run --user --scope --quiet --collect --slice=claude.slice \
          -p OOMPolicy=continue -- ${pkgs.claude-code}/bin/claude "$@"
      ''))
    ];

    # Claude Code は /theme や /effort で settings.json を書き換えるので、store へのリンクにせず
    # 書き込める実ファイルへ宣言をマージする。前回の宣言を控え、実ファイルとの差を書き戻し、
    # 前回と今回の宣言の差をリポジトリの変更として扱う。
    # 宣言にある値は宣言に戻し、書き戻された値は捨てる前に警告に出す。宣言から消した値は、
    # 書き戻されていなければ実ファイルからも消す。宣言にない値は Claude Code のものとして残す
    activation.mergeClaudeSettings =
      lib.hm.dag.entryAfter ["linkGeneration"]
      # bash
      ''
        mergeClaudeSettings() {
          local target=$1 declared=$2 state=$3 result tmp
          if [ -n "$DRY_RUN_CMD" ]; then
            echo "Merging Claude Code settings into $target"
            return 0
          fi
          # ないファイルは空の設定とみなす。控えがなければ消す値はなく、実ファイルがなければ書き戻しもない
          local current=(--argjson r '[{}]') previous=(--argjson p '[{}]')
          if [ -e "$target" ]; then
            current=(--slurpfile r "$target")
            [ -e "$state" ] && previous=(--slurpfile p "$state")
          fi
          result=$(${lib.getExe pkgs.jq} -n "''${current[@]}" "''${previous[@]}" --slurpfile n "$declared" '
            def one($x; $name):
              if ($x | length) != 1 or ($x[0] | type) != "object" then error("\($name) is not one JSON object")
              else $x[0] end;
            # 配列は 1 つの値として扱い、中へは降りない
            def leaves: to_entries[] | .key as $k | .value | if type == "object" and length > 0 then leaves | [$k] + . else [$k] end;
            def at($x; $path): try ($x | getpath($path)) catch null;
            def show($path): $path | map(".\(.)") | join("");
            one($r; "settings.json") as $r | one($p; "the previous declaration") as $p | one($n; "the declaration")
            | . as $n
            # 宣言から消した値は、宣言に残る親の直下の値ごと扱う。中身の一部だけを消すと必須のキーが
            # 欠けたり空のオブジェクトが残ったりして、Claude Code が設定ファイルごと読まなくなるので、
            # 前回の宣言と丸ごと同じなら消し、キーの追加を含めて書き戻しがあれば丸ごと残す
            | def root($l): first(range(1; ($l | length) + 1) as $i | $l[:$i] | select(at($n; .) == null));
            ([[$p | leaves][] | root(.)] | unique) as $roots
            | {
                settings: (($r | delpaths([$roots[] | select(at($r; .) == at($p; .))])) * $n),
                overwritten: [[$n | leaves][] | select(at($r; .) != at($p; .) and at($r; .) != at($n; .))
                  | "\(show(.)) = \(at($r; .) | tojson)"],
                kept: [$roots[] | select(at($r; .) != at($p; .)) | show(.)]
              }') || return 1
          # 実ファイルを置き換える前に控えと警告を済ませ、失敗しても捨てた値を見失わないようにする
          mkdir -p "$(dirname "$state")" && cat "$declared" >"$state.tmp" || return 1
          tmp=$(${pkgs.coreutils}/bin/mktemp "$target.XXXXXX") || return 1
          if ! { ${lib.getExe pkgs.jq} '.settings' <<<"$result" >"$tmp" && chmod 600 "$tmp"; }; then
            rm -f "$tmp"
            return 1
          fi
          while IFS= read -r line; do
            warnEcho "Claude Code が書き換えた設定を宣言の値に戻しました: $line"
          done < <(${lib.getExe pkgs.jq} -r '.overwritten[]' <<<"$result")
          while IFS= read -r line; do
            warnEcho "宣言から消しましたが、Claude Code が書き換えていたので残しました: $line"
          done < <(${lib.getExe pkgs.jq} -r '.kept[]' <<<"$result")
          # 作業ツリーへのリンクだった頃の実ファイルも、リンク先を書き換えずに置き換える
          ${pkgs.coreutils}/bin/mv -fT "$tmp" "$target" || return 1
          ${pkgs.coreutils}/bin/mv -fT "$state.tmp" "$state"
        }
        mergeClaudeSettings ${lib.escapeShellArgs [
          "${config.xdg.configHome}/claude/settings.json"
          "${config.xdg.dataHome}/claude-settings/settings.json"
          "${config.xdg.stateHome}/claude-settings/declared.json"
        ]}
      '';

    file = {
      # Claude Code が型定義と tsconfig.json を mod フォルダへ書き込むため、store ではなく作業ツリーを指す
      ".config/claude/mods".source = config.lib.file.mkOutOfStoreSymlink "${dotfilesDir}/config/claude/mods";
      # Claude Code は bridge-spawn などを CLAUDE_CONFIG_DIR ではなく homedir 直下の .claude に書くため、
      # 同じディレクトリへ寄せる
      ".claude".source = config.lib.file.mkOutOfStoreSymlink "${config.xdg.configHome}/claude";
      ".config/claude/CLAUDE.md".source = ../../../config/claude/.CLAUDE.md;
      ".config/claude/skills".source = ../../../config/claude/skills;
      ".config/claude/rules".source = ../../../config/claude/rules;
      ".config/claude/file-suggestion.sh" = {
        source = ../../../config/claude/file-suggestion.sh;
        executable = true;
      };
      ".config/claude/statusline.sh" = {
        source = ../../../config/claude/statusline.sh;
        executable = true;
      };
      ".config/claude/keybindings.json".text = builtins.toJSON {
        "$schema" = "https://platform.claude.com/docs/schemas/claude-code/keybindings.json";
        "$docs" = "https://code.claude.com/docs/en/keybindings";
        bindings = [
          {
            context = "Chat";
            bindings = {
              "ctrl+s" = null;
              "alt+q" = "chat:stash";
              # Herdr / Rex のショートカット (config/terminal/scripts/lib.sh) が送るキー。
              # 入力欄に打つと書きかけごと送信されるが、キーからなら書きかけを残したまま実行される。
              # /exit は書きかけを残さず終了するので割り当てない。
              # 手で押すキーとしては Herdr / Rex の alt+1..9 (focus_agent) に取られて届かない
              "alt+7" = "command:copy";
              "alt+8" = "command:clear";
            };
          }
        ];
      };
    };
  };
}

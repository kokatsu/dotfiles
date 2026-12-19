{
  config,
  inputs,
  lib,
  pkgs,
  dotfilesDir,
  isWSL,
  ...
}: let
  flavor = config.catppuccin.flavor;
  p = config.catppuccinLib.palettes.${flavor};
  accent = p.${config.catppuccin.accent};

  # herdr 組み込みの Catppuccin は Mocha (catppuccin) と Latte だけ。ダーク flavor は
  # catppuccin を土台に、組み込み Mocha と同じ対応で各トークンを差し替える
  theme =
    if flavor == "latte"
    then {name = "catppuccin-latte";}
    else {
      name = "catppuccin";
      custom =
        {
          panel_bg = p.mantle.hex;
          active_row_bg = p.base.hex;
          selection_bg = p.surface0.hex;
          surface_dim = p.base.hex;
        }
        // lib.genAttrs [
          "surface0"
          "surface1"
          "overlay0"
          "overlay1"
          "text"
          "subtext0"
          "mauve"
          "green"
          "yellow"
          "red"
          "blue"
          "teal"
          "peach"
        ] (name: p.${name}.hex);
    };

  scriptsDir = "${config.xdg.configHome}/herdr/scripts";
  # Rex と共有するスクリプト (terminal-scripts.nix)
  sharedScriptsDir = "${config.xdg.configHome}/terminal/scripts";
  # rows_by_agent は既定の行構成を丸ごと置き換えるため、表示したい行をすべて指定する。
  # OSC タイトルは Claude Code のセッション要約と Codex のスレッド名を表示する。
  # herdr-collapse-idle-agents.patch は idle のエージェントを 1 行目だけに畳むため、
  # 同じ workspace のセッションを見分けられるよう 1 行目にタブ名を置く。
  # $wsnum は Spaces と同じ太字にし、エージェント名の色で種類を区別する。
  agentRows = color: [
    [
      "state_icon"
      {
        token = "$wsnum";
        fg = p.subtext0.hex;
        bold = true;
        dim = false;
      }
      {
        token = "tab";
        fg = p.subtext0.hex;
        bold = false;
        dim = false;
      }
    ]
    ["workspace"]
    [
      {
        token = "agent";
        fg = color;
        bold = false;
        dim = false;
      }
    ]
    [
      {
        token = "terminal_title_stripped";
        fg = p.subtext0.hex;
        bold = false;
        dim = false;
      }
    ]
  ];

  # config/herdr/scripts/*.sh を列挙して home.file エントリを生成する。
  # スクリプトを足すたびにこのファイルへ 1 件ずつ書き足す手間をなくすため。
  # regular file のみ拾うのでサブディレクトリは対象外
  scriptsSrc = ../../../config/herdr/scripts;
  scriptEntries =
    lib.mapAttrs' (name: _:
      lib.nameValuePair ".config/herdr/scripts/${name}" {
        source = scriptsSrc + "/${name}";
        executable = true;
      })
    (lib.filterAttrs
      (name: type: type == "regular" && lib.hasSuffix ".sh" name)
      (builtins.readDir scriptsSrc));
in {
  # herdr: テーマは catppuccin.flavor から導出する (上の theme)。accent はアクティブ
  # ペイン枠色を担うキー (ui.accent)。他ツールと同じ catppuccin.accent へ揃える
  #
  # [[keys.command]] のポップアップ (config/herdr/scripts/*.sh と config/terminal/scripts/*.sh) は bind 時点での
  # 条件分岐ができないため claude/codex 判定はスクリプト内で実行時に行う。
  #
  # Claude Code Stop/Notification hook は herdr 配下では通知しない。
  # 組み込みトーストに加え、macOS は macos-notify がデスクトップ通知を出す。
  #
  # [keys] は herdr を macOS の常用マルチプレクサとした再構築 (WezTerm は
  # タブ/ペイン管理を全撤去した薄い GUI シェル) に合わせた配置:
  # - prefix+t 新タブは ctrl+t の筋肉記憶に寄せたもの
  # - alt+矢印 focus_pane は tmux/WezTerm 時代の direct キーを踏襲
  #   (WezTerm 側の OPT+矢印 SendString と Alt 系バインドは撤去済みが前提)
  # - alt+1..9 focus_agent は左右どちらの Option でも可
  #   (wezterm.lua で send_composed_key_* = false)
  # - alt+shift+左右 move_tab_* はタブの並べ替え。alt+矢印 と
  #   違い WezTerm 側に元から binding がないため無効化不要
  # 明示していないキーは herdr デフォルト (split_vertical=prefix+v,
  # split_horizontal=prefix+minus, close_pane=prefix+x, settings=prefix+s, zoom=prefix+z,
  # switch_tab=prefix+1..9, workspace_picker=prefix+w,
  # new_worktree=prefix+shift+g, edit_scrollback=prefix+e,
  # open_notification_target=prefix+o 等) を継承。
  #
  # [experimental] は日本語 IME 対策: prefix モード中の ASCII 入力ソース切替と、
  # Claude Code/codex/pi ペインでの IME 候補窓追従。
  programs.herdr = {
    enable = true;
    settings = {
      onboarding = false;
      inherit theme;
      ui = {
        accent = accent.hex;
        show_agent_labels_on_pane_borders = true;
        # デフォルトの "auto" は分割していないペインに枠を描かないので、単独
        # ペインのタブでは上の agent label も出ない。"always" は
        # pane_outer_borders (デフォルト true) が有効なら単独ペインにも枠を描く。
        # ドキュメントは show_agent_labels_on_pane_borders を "split pane
        # borders" としか書いていないが、0.9.0 の実機では単独ペインの枠にも
        # ラベルが載ることを確認済み。代償は単独ペインのタブすべてで縦 2 行と
        # 横 2 桁
        pane_borders = "always";
        # デフォルトの "dots" は色だけで状態を示すため、idle と、エージェントを
        # 起動していないシェルが返す unknown がどちらも緑になり区別が付かない。
        # "symbols" は blocked/working/done/idle/unknown に固有のグリフを当てる
        status_indicators = "symbols";
        # デフォルトの "{hostname}: {workspace}" だと WezTerm 側のタブタイトル
        # (format.lua が表示幅で省略) が長いホスト名だけで埋まり実質固定表示に
        # なるため workspace/tab に差し替える
        window_title = "{workspace}: {tab}";
        # Agents は下の rows_by_agent で 1 エージェントを 4 行に分けており
        # 1 行あたりの情報が少ないので、デフォルト (26) より詰める
        sidebar_width = 22;

        # タブ行の右端に Claude Code のコストを出す。ペインごとの statusline に
        # 同じ数字を並べる代わりに、ウィンドウ全体で 1 箇所に集約する
        # (config/claude/statusline.sh は CC_STATUSLINE_SHOW_COST=0 を
        # 渡してペイン側の行を落としている)。
        #
        # cc-statusline は stdin が空でもコスト行を出し、かつその場合は
        # 1 行しか出さない。herdr はコマンド出力の最終行だけを採用するため、
        # 行を選り分けるラッパースクリプトは要らない。
        tab_bar_right = [
          {
            type = "command";
            command = "CC_STATUSLINE_SHOW_BLOCK=0 ${config.home.profileDirectory}/bin/cc-statusline";
            interval_seconds = 60;
            timeout_seconds = 1;
          }
          # text の空白は trim されないので、右端に1桁の余白ができる。
          {
            type = "text";
            text = " ";
          }
        ];
        sidebar = {
          agents = {
            row_gap = 1;
            rows_by_agent = {
              claude = agentRows p.peach.hex;
              codex = agentRows p.blue.hex;
              pi = agentRows p.pink.hex;
            };
          };
          spaces = {
            # $number は numbering プラグインが提供する。
            rows = [
              [
                "state_icon"
                {
                  token = "$number";
                  fg = p.subtext0.hex;
                  bold = true;
                  dim = false;
                }
                {
                  token = "workspace";
                  bold = true;
                }
              ]
              ["branch" "git_status"]
            ];
            row_gap = 1;
          };
        };
        # macOS のデスクトップ通知は macos-notify が担当する。
        toast.delivery = "herdr";
        sound.enabled = pkgs.stdenv.hostPlatform.isLinux;
      };
      experimental = {
        switch_ascii_input_source_in_prefix = true;
        reveal_hidden_cursor_for_cjk_ime = true;
        cjk_ime_agents = ["claude" "codex" "pi"];
      };
      keys = {
        prefix = "ctrl+space";
        # デタッチは押し間違えると作業中のセッションから抜けてしまうので shift 必須にする
        detach = "prefix+shift+q";
        new_tab = "prefix+t";
        previous_tab = ["alt+shift+h" "prefix+p"];
        next_tab = ["alt+shift+l" "prefix+n"];
        move_tab_previous = "alt+shift+left";
        move_tab_next = "alt+shift+right";
        # macOS では Karabiner が物理 Ctrl を Cmd に入れ替えているため、
        # Karabiner のターミナル向けルールで Cmd+Option+Shift+矢印 を Ctrl に戻している
        resize_pane_left = "ctrl+shift+alt+left";
        resize_pane_down = "ctrl+shift+alt+down";
        resize_pane_up = "ctrl+shift+alt+up";
        resize_pane_right = "ctrl+shift+alt+right";
        swap_pane_left = "prefix+shift+left";
        swap_pane_down = "prefix+shift+down";
        swap_pane_up = "prefix+shift+up";
        swap_pane_right = "prefix+shift+right";
        focus_pane_left = "alt+left";
        focus_pane_down = "alt+down";
        focus_pane_up = "alt+up";
        focus_pane_right = "alt+right";
        last_pane = "prefix+space";
        focus_agent = "alt+1..9";
        previous_workspace = "alt+shift+k";
        next_workspace = "alt+shift+j";
        switch_workspace = "prefix+alt+1..9";
        # デフォルトの prefix+b を下の custom command に譲り、使用頻度の低い
        # サイドバー切替を別キーへ移す
        toggle_sidebar = "prefix+shift+b";

        command =
          [
            # Herdr の agent list 順。末尾では先頭へ折り返し、該当がなければ通知する
            {
              key = "prefix+b";
              type = "shell";
              command = "${scriptsDir}/focus-next-blocked-agent.sh";
              description = "次の blocked エージェントへ移動";
            }
            {
              key = "prefix+y";
              type = "shell";
              command = "${sharedScriptsDir}/copy-last-output.sh";
              description = "直前のコマンドと出力をコピー (エージェントでは /copy)";
            }
            {
              key = "prefix+shift+y";
              type = "popup";
              command = "${sharedScriptsDir}/copy-claude-response.sh";
              description = "Claude Code: 応答を選んでコピー";
              width = "90%";
              height = "80%";
            }
            {
              key = "prefix+alt+c";
              type = "popup";
              command = "${sharedScriptsDir}/path-pick-fzf.sh";
              description = "パス選択 (fzf)";
              width = "90%";
              height = "80%";
            }
            {
              key = "prefix+alt+y";
              type = "popup";
              command = ''cd "''${HERDR_ACTIVE_PANE_CWD:?HERDR_ACTIVE_PANE_CWD is not set}" && exec yazi'';
              description = "Yazi";
              width = "90%";
              height = "90%";
            }
            {
              key = "prefix+alt+o";
              type = "popup";
              command = "${sharedScriptsDir}/pick-agent-path.sh";
              description = "エージェントのパスを選んでコピー / 開く";
              width = "90%";
              height = "80%";
            }
            {
              key = "prefix+m";
              type = "popup";
              command = "${sharedScriptsDir}/prompt-pick.sh";
              description = "定型プロンプトを選んで送信 (.kokatsu/prompts)";
              width = "80%";
              height = "80%";
            }
            {
              key = "prefix+alt+v";
              type = "shell";
              command = "${sharedScriptsDir}/paste-clipboard-image.sh";
              description = "クリップボードの画像を保存してパスを送る";
            }
            # alt+l は nvim の mini.move (<M-l>) を奪うため prefix 側に置く。
            # prefix+l の既定 (focus_pane_right) は上で alt+矢印 に移してあるので空いている
            {
              key = "prefix+l";
              type = "popup";
              command = ''cd "''${HERDR_ACTIVE_PANE_CWD:?HERDR_ACTIVE_PANE_CWD is not set}" && exec lazygit'';
              description = "Lazygit";
              width = "90%";
              height = "90%";
            }
            # ステータスバーのアイコンは色でしか状態を示さないので、詳細を見る動線を
            # キーに割り当てる。ブラウザを開いて通知を出すだけで端末を使わないため
            # type は shell
            {
              key = "alt+i";
              type = "shell";
              command = "${sharedScriptsDir}/status-open.sh";
              description = "異常のあるサービスの Statuspage を開く";
            }
            # Claude Code / Codex のキー設定はスラッシュコマンドを割り当てられないため、
            # herdr 側から入力として送る。
            # prefix+c / prefix+q の既定 (new_tab / detach) は上で別キーへ移してあるので空いている
            {
              key = "prefix+c";
              type = "shell";
              command = "${sharedScriptsDir}/send-agent-command.sh new";
              description = "エージェントの会話をリセットする (/clear, Pi は /new)";
            }
            {
              key = "prefix+q";
              type = "shell";
              command = "${sharedScriptsDir}/send-agent-command.sh quit";
              description = "エージェントを終了する (/exit, Pi は /quit)";
            }
          ]
          # feed-watch がデータを作るのは WSL だけ (watch.nix)
          ++ lib.optional isWSL {
            key = "prefix+f";
            type = "popup";
            command = "${scriptsDir}/feed-open.sh";
            description = "未読フィードを開く";
            width = "80%";
            height = "80%";
          };
      };
    };
  };

  home.file =
    {
      # Claude Code / Codex の SessionStart から呼ぶ agent session 報告フック。
      # 公式のフックは `herdr integration install` で入れず、herdr をビルドしたソースから
      # 直接置いて、このフックから呼ぶ。
      # 両エージェントで共有するため、配置はこのファイルだけが持つ
      # (claude-code.nix / codex/ 側では扱わない)
      ".config/herdr/hooks/report-agent-session.sh" = {
        source = ../../../config/herdr/hooks/report-agent-session.sh;
        executable = true;
      };
      ".config/herdr/hooks/herdr-agent-state-claude.sh".source = "${inputs.herdr-src}/src/integration/assets/claude/herdr-agent-state.sh";
      ".config/herdr/hooks/herdr-agent-state-codex.sh".source = "${inputs.herdr-src}/src/integration/assets/codex/herdr-agent-state.sh";

      # Pi の状態とセッションを herdr に報告する拡張。`herdr integration install pi` が
      # 書き出すものと同じファイルを、herdr をビルドしたソースから直接置くので
      # herdr の更新に追従する。置き場所は PI_CODING_AGENT_DIR (default.nix) の extensions
      ".config/pi/extensions/herdr-agent-state.ts".source = "${inputs.herdr-src}/src/integration/assets/pi/herdr-agent-state.ts";

      # ローカルの config/herdr/plugins は home.file で配置しない:
      # plugin link が symlink を解決して plugin_root が /nix/store になり、
      # rebuild のたびに store パスが変わって登録が陳腐化するため。
      # リポジトリの実パスの登録は下の linkHerdrPlugins が行う
    }
    // scriptEntries;

  # plugin link は plugins.json を直接書くだけでサーバ起動を必要とせず、
  # 登録済み ID の再 link も冪等 (キャッシュされた manifest が更新されるため
  # herdr-plugin.toml 編集後の再登録を兼ねる)。いずれも 0.8.0 で確認済み。
  # ただし disable 済みのプラグインは再 link で enabled に戻るので、手で
  # 無効化して使う運用に変えるならその行を外すこと。
  #
  # numbering は kokatsu/herdr-numbering に切り出したので flake input の
  # store パスを登録する。pin を変えたときだけパスが変わるため陳腐化しない。
  # macos-notify はこのリポジトリに置いているため、チェックアウトの実パスを登録する
  home.activation.linkHerdrPlugins =
    lib.hm.dag.entryAfter ["linkGeneration"]
    (
      # bash
      ''
        $DRY_RUN_CMD ${pkgs.herdr}/bin/herdr plugin link \
          "${inputs.herdr-numbering}" > /dev/null
      ''
      + lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
        $DRY_RUN_CMD ${pkgs.herdr}/bin/herdr plugin link \
          "${dotfilesDir}/config/herdr/plugins/macos-notify" > /dev/null
      ''
    );
}

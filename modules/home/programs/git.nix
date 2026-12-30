{
  config,
  lib,
  pkgs,
  ...
}: {
  # 参考: https://blog.gitbutler.com/how-git-core-devs-configure-git/
  programs.git = {
    enable = true;
    signing.format = null;
    # delta の Git 連携が `git add -p` に入れる `delta --color-only` を上書きする。
    # delta は max-line-length を超えた部分を切り詰めるため、ステージする変更の
    # 箇所が見えないまま確認が出る。上限を外すと長い行で極端に遅くなるので、
    # git 自身の色付きの差分をそのまま通す。settings 経由だと mkForce が
    # iniContent まで届かない
    iniContent.interactive.diffFilter = lib.mkForce "cat";
    settings = {
      alias = {
        a = "add";
        aa = "add --all";
        au = "add -u";
        b = "branch --list";
        # https://github.com/sharkdp/bat#git-diff
        bd = "!git diff --name-only -z --relative --diff-filter=d | xargs -0 bat --diff --";
        cm = "commit -m";
        co = "checkout";
        cp = "cherry-pick";
        d = "-c diff.external=difft diff";
        ds = "-c diff.external=difft diff --staged";
        d1 = "-c diff.external=difft diff HEAD^";
        f = "fetch origin";
        fd = "!git branch --format='%(refname:short)' | fzf --preview 'git log -1 --color=always --stat {-1}' --preview-window=right,60% | xargs git checkout";
        l = "log --date=format-local:'%Y/%m/%d %a %H:%M' --pretty=format:'%C(yellow)%h %C(bold blue)(%ad)%C(auto)%d %C(reset)%s %C(bold magenta)<%an>' --graph";
        la = "log --date=format-local:'%Y/%m/%d %a %H:%M' --pretty=format:'%C(yellow)%h %C(bold blue)(%ad)%C(auto)%d %C(reset)%s %C(bold magenta)<%an>' --graph --all --date-order";
        lf = "log --pretty=fuller";
        # Conventional Commit の種類ごとに背景色とアイコンを付ける。
        # https://www.nerdfonts.com/cheat-sheet
        lg = let
          p = config.catppuccinLib.palettes.${config.catppuccin.flavor};
          rgb = color: "${toString color.rgb.r};${toString color.rgb.g};${toString color.rgb.b}";
          # 件名は %C(reset) が出す ESC[m の直後に始まる。途中の語には合わせない
          badge = type: color: icon: ''-e 's/(\x1b\[m)(${type}(\([^)]*\))?!?:)/\1\x1b[48;2;${rgb color};38;2;${rgb p.base}m ${icon} \2 \x1b[0m/' '';
        in
          lib.concatStrings [
            "!f() { git log --pretty=format:'%C(yellow)%h %C(bold blue)(%ad)%C(auto)%d %C(reset)%s %C(bold magenta)<%an>' -n 30 --color=always \"$@\" | sed -E "
            (badge "feat" p.sky "󱕅") # nf-md-shimmer
            (badge "fix" p.red "󰃤") # nf-md-bug
            (badge "chore" p.mauve "󰃢") # nf-md-broom
            (badge "docs" p.teal "󰈙") # nf-md-file_document
            (badge "style" p.peach "󰏘") # nf-md-palette
            (badge "test" p.lavender "󰙨") # nf-md-test_tube
            (badge "refactor" p.green "") # nf-fa-recycle
            (badge "ci" p.blue "󱓞") # nf-md-rocket_launch
            (badge "build" p.pink "󰡢") # nf-md-crane
            (badge "perf" p.yellow "") # nf-fa-bolt
            "; }; f"
          ];
        lh = "log --date=format-local:'%Y/%m/%d %a %H:%M' --pretty=format:'%C(yellow)%H %C(bold blue)(%ad)%C(auto)%d %C(reset)%s %C(bold magenta)<%an>' --graph";
        lm = "!f() { author=$(git config user.name); git log --date=format-local:'%Y/%m/%d %a %H:%M' --pretty=format:'%C(yellow)%h %C(bold blue)(%ad)%C(auto)%d %C(reset)%s' --author=\"$author\" --graph; }; f";
        ls = "log --date=format-local:'%Y/%m/%d %a %H:%M' --pretty=format:'%C(yellow)%h %C(bold blue)(%ad) %C(reset)%C(brightblack)[%cd]%C(auto)%d %C(reset)%s %C(bold magenta)<%an>' --graph";
        l1 = "log -1";
        m = "merge";
        now = "commit --amend --no-edit --date=now";
        p = "pull";
        po = "push origin HEAD";
        rb = "rebase";
        rh = "reset --hard";
        rh0 = "reset --hard HEAD";
        rs = "reset --soft";
        rs1 = "reset --soft HEAD^";
        s = "status";
        sw = "switch";
        swc = "switch -c";
        wip = "commit -am 'chore(wip): :construction: work in progress'";
      };
      branch = {
        sort = "-committerdate";
      };
      color = {
        status = {
          added = "green";
          changed = "yellow";
          untracked = "red";
        };
      };
      column = {
        # git branch や git tag などのコマンド出力を自動的にカラム表示する。
        ui = "auto";
      };
      commit = {
        verbose = true;
      };
      core = {
        editor = "nvim";
        # 日本語ファイル名をエスケープせずそのまま表示する。
        quotepath = false;
        untrackedCache = true;
        # WSL の /mnt/c (NTFS) では fsmonitor デーモンの Unix ソケットが作れない。
        fsmonitor = pkgs.stdenv.hostPlatform.isDarwin;
      };
      diff = {
        algorithm = "histogram";
        colorMoved = "plain";
        # インデントだけ変えたブロックも移動として扱う。
        colorMovedWS = "allow-indentation-change";
        mnemonicPrefix = true;
      };
      fetch = {
        prune = true;
        # ローカル専用・他リモート由来のタグを fetch で消さない。
        pruneTags = false;
        all = true;
        # pack を受け取るたびに commit-graph を更新し、log --graph などを速くする。
        writeCommitGraph = true;
      };
      help = {
        # コマンド名を間違えた場合、補正候補の実行前に確認する。
        autocorrect = "prompt";
      };
      init = {
        defaultBranch = "main";
      };
      pull = {
        # マージではなくリベースする (rebase.autoStash / updateRefs も有効になる)。
        rebase = true;
      };
      push = {
        autoSetupRemote = true;
        followTags = true;
        # --force-with-lease 時に、リモートの更新をローカルへ取り込み済みかも検査する。
        useForceIfIncludes = true;
      };
      rebase = {
        # インタラクティブリベースで fixup! や squash! を自動的に適切な位置へ移す。
        autoSquash = true;
        autoStash = true;
        # todo の行が消えていたら停止する (意図的に落とす場合は drop を使う)。
        missingCommitsCheck = "error";
        updateRefs = true;
      };
      rerere = {
        # コンフリクトの解消結果を記録し、同じコンフリクトが再発した際に再利用する。
        enabled = true;
        # 再利用した解消結果をインデックスにも反映する。
        autoupdate = true;
      };
      safe = {
        # クローンしたリポジトリの中に置かれた bare リポジトリを自動で使わず、その設定にある
        # core.fsmonitor などのコマンドを実行しない。bare で作業するときは --git-dir を渡す。
        bareRepository = "explicit";
      };
      tag = {
        # バージョン番号として降順にソートする (v1.10.0 が v1.9.0 より上にくる)。
        sort = "-version:refname";
      };
      transfer = {
        # URL に平文の認証情報が埋め込まれていた場合、警告ではなく失敗させる。
        credentialsInUrl = "die";
        # 壊れた・危険なオブジェクトを受け取ったら fetch / receive を中断する。
        fsckObjects = true;
      };
      user = {
        # user.name / user.email を推測せず、設定ファイルに明示された値だけを使う。
        useConfigOnly = true;
      };
    };
    ignores = [
      ".kokatsu"
      ".bookmarks"
      ".local"
      "*.local"
      "*.local.*"
      ".env"
      ".env.*"
      ".DS_Store"
      ".direnv"
    ];
    # binary ではなく -diff にする。binary は -merge も含み、mergiraf.nix の
    # "* merge=mergiraf" を打ち消してしまう。flake.lock / Cargo.lock は差分を読むので対象外。
    attributes = [
      "package-lock.json -diff"
      "pnpm-lock.yaml -diff"
      "yarn.lock -diff"
      "bun.lock -diff"
      "bun.lockb -diff"
    ];
  };

  # config.local を先に読み、共通設定が後から上書きする。
  xdg.configFile."git/config".text = lib.mkBefore (lib.generators.toGitINI {
    include.path = "./config.local";
  });

  # git の pager を delta にする。difftastic は
  # alias (d/ds/d1) と lazygit から使い、その出力は delta をそのまま通過する。
  # 参考: https://speakerdeck.com/pipepasta/env-for-diff
  programs.delta = {
    enable = true;
    enableGitIntegration = true;
    options = {
      side-by-side = true;
      line-numbers = true;
      navigate = true;
      # 既定 (折り返し 2 行、3000 文字で切り詰め) では長い行の後半の変更が
      # 見えない。一方で無制限にすると行内の差分計算が行長の 2 乗程度で重くなり、
      # 100KB の 1 行で 2 分以上かかる。切り詰めた行も変更行として色が付き、
      # 行末に → が出る。wrap-max-lines が有限なら side-by-side の切り詰め位置は
      # 表示幅から決まり、max-line-length は unified 表示 (lazygit の狭い欄) に効く
      wrap-max-lines = 50;
      max-line-length = 10000;
      # 日本語は空白で区切られないため、既定の \w+ だと句読点までが 1 語になる。
      # 漢字・かなは 1 文字ずつ、英数字は単語単位で比較する
      word-diff-regex = "[\\p{Han}\\p{Hiragana}\\p{Katakana}]|[A-Za-z0-9_]+";
    };
  };
}

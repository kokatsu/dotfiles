{
  lib,
  isWSL,
  ...
}: {
  programs.fzf = {
    enable = true;

    # 素の fzf 起動時のファイル列挙 (FZF_DEFAULT_COMMAND)
    defaultCommand = "fd --type f --hidden --strip-cwd-prefix --exclude .git";

    # 全 fzf 起動の共通オプション (FZF_DEFAULT_OPTS)
    # 色は themes/catppuccin-env.nix の FZF_DEFAULT_OPTS_FILE で読み込むため指定しない
    defaultOptions =
      [
        "--height=60%"
        "--layout=reverse"
        "--border=rounded"
        "--info=inline-right"
        "--cycle"
        "--bind=ctrl-/:toggle-preview"
        "--bind=ctrl-left:backward-word,ctrl-right:forward-word"
      ]
      ++ lib.optionals isWSL [
        # WSLg が X と Windows のクリップボードを同期する。fzf はこの引用を解釈する。
        "--bind='ctrl-y:execute-silent(printf %s {} | xsel -ib)'"
      ];

    # Ctrl+T: ファイル選択 (FZF_CTRL_T_COMMAND / FZF_CTRL_T_OPTS)
    fileWidget = {
      command = "fd --type f --hidden --strip-cwd-prefix --exclude .git";
      options = [
        "--scheme=path"
        "--preview 'bat --color=always --style=numbers --line-range=:200 {}'"
        "--preview-window=right:60%:wrap"
      ];
    };

    # Alt+C: cd 先選択 (FZF_ALT_C_COMMAND / FZF_ALT_C_OPTS)
    changeDirWidget = {
      command = "fd --type d --hidden --strip-cwd-prefix --exclude .git";
      options = [
        "--scheme=path"
        "--preview 'eza --tree --color=always --level=2 {} | head -200'"
      ];
    };
  };
}

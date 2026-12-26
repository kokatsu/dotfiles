# ------------------------------------------------------------------------------
# Zsh Profiling
# ------------------------------------------------------------------------------

# zmodload zsh/zprof && zprof

# ------------------------------------------------------------------------------
# Plugins
# ------------------------------------------------------------------------------

# 各プラグインは Home Manager が配置する (programs/zsh.nix)
ZSH_PLUGIN_DIR=$ZDOTDIR/plugins

# fpath 設定（autoload 用、コスト: ~0ms）
fpath=(
  ${ZSH_PLUGIN_DIR}/git/functions
  ${ZSH_PLUGIN_DIR}/utility/functions
  ${ZSH_PLUGIN_DIR}/zsh-completions
  ${XDG_STATE_HOME:-$HOME/.local/state}/nix/profile/share/zsh/site-functions
  ${fpath}
)
autoload -Uz -- git-alias-lookup git-branch-current git-branch-default \
  git-branch-delete-interactive git-branch-remote-tracking git-dir \
  git-edit-unmerged git-ignore-add git-root git-stash-clear-interactive \
  git-stash-recover git-submodule-move git-submodule-remove git-sync mkcd mkpw

# 即座に読み込み（プロンプト表示に必須）
source ${ZSH_PLUGIN_DIR}/zsh-defer/zsh-defer.plugin.zsh
source ${ZSH_PLUGIN_DIR}/evalcache/evalcache.plugin.zsh
source ${ZSH_PLUGIN_DIR}/environment/init.zsh
# EDITOR=nvim だと main が viins になり、input の bindkey が emacs に届かないため先に切り替える
bindkey -e
source ${ZSH_PLUGIN_DIR}/input/init.zsh

# 遅延タスクが残っている間は許可リスト型の zsh-startup キーマップで受ける。
# 文字入力はその場で処理し、それ以外のキー (Enter、Tab、Space、矢印など) は
# 残りの初期化を済ませてから main で再入力し、zeno などの割り当てに処理させる。
# _zsh_defer_tasks ("delay opts cmd") と _zsh-defer-apply は zsh-defer の内部実装
_zsh-startup-flush() {
  emulate -L zsh
  {
    while (( $#_zsh_defer_tasks )); do
      _zsh-defer-apply "${_zsh_defer_tasks[1]#* }"
      shift _zsh_defer_tasks
    done
  } always {
    zle -K main
  }
  # 押されたキーの残り (矢印の [A など) は zle が先に入力へ戻しているため、前に足すと元の並びになる
  zle -U -- "$KEYS"
}
zle -N _zsh-startup-flush
bindkey -N zsh-startup
bindkey -M zsh-startup -R '^@-^_' _zsh-startup-flush
bindkey -M zsh-startup ' ' _zsh-startup-flush
bindkey -M zsh-startup -R '!-~' self-insert
bindkey -M zsh-startup -R '\M-^@-\M-^?' self-insert
bindkey -M zsh-startup '^?' backward-delete-char '^H' backward-delete-char
bindkey -M zsh-startup '^[[200~' bracketed-paste
# Ctrl+C で初期化が中断されても、次の行で zsh-startup に戻して復旧させる
_zsh-startup-line-init() {
  (( ! $#_zsh_defer_tasks )) || zle -K zsh-startup
}
autoload -Uz add-zle-hook-widget
add-zle-hook-widget zle-line-init _zsh-startup-line-init

# edit-command-line は input モジュールが autoload と zle -N 済み
bindkey '^G' edit-command-line
bindkey '^[q' push-line-or-edit
autoload -Uz copy-earlier-word && zle -N copy-earlier-word
bindkey '^[,' copy-earlier-word

# Rex のレイアウト操作 (rex/init.lua の start_agents) が ^X^A<エージェント名> を送る。
# PS1 では下書きを push-line で退避してから起動し (終了後に戻る)、
# PS2 などでは下書きを実行しないよう何もしない
_rex-start-agent() {
  [[ $CONTEXT == start ]] || return 0
  zle push-line
  # 先頭の空白で履歴に残さない (hist_ignore_space)
  BUFFER=" ${KEYS#$'\C-x\C-a'}"
  zle accept-line
}
zle -N _rex-start-agent
bindkey '^X^Aclaude' _rex-start-agent
bindkey '^X^Acodex' _rex-start-agent

# 遅延読み込み（初回プロンプト後に読み込み）
# -a +1 +2: 全フラグ無効 → stdout/stderr リダイレクトのみ有効
# 個別タスクにすることで、タスク間で KEYS_QUEUED_COUNT を確認し、
# 文字入力があれば次のタスクより先に表示する（入力応答性優先）
zsh-defer -a +1 +2 source ${ZSH_PLUGIN_DIR}/utility/init.zsh
zsh-defer -a +1 +2 source ${ZSH_PLUGIN_DIR}/git/init.zsh
zsh-defer -a +1 +2 source ${ZSH_PLUGIN_DIR}/termtitle/init.zsh
# carapace は登録用のスクリプトを作るときに標準の fpath だけで compinit を実行し、
# $ZDOTDIR/.zcompdump を書き直すことがあるため、別の名前で保存する
zstyle ':zim:completion' dumpfile $ZDOTDIR/.zcompdump-zim
zsh-defer -a +1 +2 source ${ZSH_PLUGIN_DIR}/completion/init.zsh
zsh-defer -a +1 +2 source ${ZSH_PLUGIN_DIR}/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
zsh-defer -a +1 +2 source ${ZSH_PLUGIN_DIR}/zsh-history-substring-search/zsh-history-substring-search.zsh
zsh-defer -a +1 +2 source ${ZSH_PLUGIN_DIR}/zsh-autosuggestions/zsh-autosuggestions.zsh
zsh-defer -a +1 +2 -c 'bindkey "^[g" autosuggest-clear'

# ↑↓ を substring 検索に割り当てる (プラグイン側は bindkey を一切設定しないため、
# 未指定だと zim input モジュールの up/down-line-or-history のままロードだけされる)
# ^[[A/^[[B は通常モード、^[OA/^[OB は application cursor モード (WezTerm)
zsh-defer -a +1 +2 -c 'bindkey "^[[A" history-substring-search-up; bindkey "^[OA" history-substring-search-up'
zsh-defer -a +1 +2 -c 'bindkey "^[[B" history-substring-search-down; bindkey "^[OB" history-substring-search-down'

# ------------------------------------------------------------------------------
# zeno.zsh (https://github.com/yuki-yano/zeno.zsh)
# ------------------------------------------------------------------------------

export ZENO_HOME="${XDG_CONFIG_HOME}/zeno"
export ZENO_GIT_CAT="bat --color=always"
export ZENO_GIT_TREE="eza --tree"
# 依存は Nix パッケージに同梱されているため、起動時の取得を止める。
export ZENO_DISABLE_EXECUTE_CACHE_COMMAND=1

# fzf key bindings (Ctrl+T, Alt+C) — zeno より先に読み込み、Tab/Ctrl+R は zeno が上書き
zsh-defer -a +1 +2 _evalcache fzf --zsh

zsh-defer -a +1 +2 source ${ZSH_PLUGIN_DIR}/zeno.zsh/zeno.zsh
zsh-defer -a +1 +2 -c '(( $+widgets[zeno-auto-snippet] )) && bindkey " " zeno-auto-snippet'
zsh-defer -a +1 +2 -c '(( $+widgets[zeno-auto-snippet-and-accept-line] )) && bindkey "^m" zeno-auto-snippet-and-accept-line'
zsh-defer -a +1 +2 -c '(( $+widgets[zeno-completion] )) && bindkey "^i" zeno-completion'
zsh-defer -a +1 +2 -c '(( $+widgets[zeno-smart-history-selection] )) && bindkey "^r" zeno-smart-history-selection'
zsh-defer -a +1 +2 -c '(( $+widgets[zeno-insert-space] )) && bindkey "^x " zeno-insert-space'
zsh-defer -a +1 +2 -c 'bindkey "^x^m" accept-line'
# サーバはシェルごと (ZENO_SOCK が PID 単位) で、既定では最初の widget 呼び出し時に起動し
# 0.1 秒刻みでソケットを待つため、新しいタブの最初の Space/Enter が約 0.1 秒止まる。
# 待たずに裏で起動しておく
_zeno-prestart() {
  [[ -n $ZENO_SOCK && ! -S $ZENO_SOCK ]] || return
  # 親ディレクトリ作成は本来 zeno-start-server が担う
  [[ -d ${ZENO_SOCK:h} ]] || mkdir -p ${ZENO_SOCK:h}
  nohup $ZENO_ROOT/bin/zeno-server >/dev/null 2>&1 &!
  # ソケット作成前に終了しても zshexit の zeno-stop-server が止められるよう直接記録する
  # (zeno-set-pid はソケット経由でしか PID を得られない)
  ZENO_PID=$!
  # ソケット作成前に widget が呼ばれると zeno-start-server がソケットを消して 2 台目を起動し、
  # こちらは止める手段のないまま残るため、先に止めさせる。終了を待たないと、こちらの
  # SIGTERM ハンドラがソケットをパスで消すときに 2 台目のソケットまで消してしまう
  functions[zeno-start-server]='[[ -n $ZENO_PID ]] && zeno-stop-server; '$functions[zeno-start-server]
}
zsh-defer -a +1 +2 _zeno-prestart

# 単語区切りから / . = を外し、Ctrl+W / Alt+B などをパス構成要素単位で効かせる
# (デフォルトの WORDCHARS は / を含むため Ctrl+W がパス全体を消してしまう)
WORDCHARS=${WORDCHARS//[\/.=]}

# Ctrl+S / Ctrl+Q によるフロー制御を無効化 (誤爆でターミナルが固まるのを防ぐ)
unsetopt flow_control

# ------------------------------------------------------------------------------
# Zsh
# ------------------------------------------------------------------------------

# OS依存の設定（外部コマンドを起動せず Zsh 組み込み値から判定）
local os
case $OSTYPE in
  darwin*) os=darwin ;;
  linux*) os=linux ;;
esac
[[ -n $os && -f $ZDOTDIR/"$os".zsh ]] && . $ZDOTDIR/"$os".zsh

# 作業ツリーにあるローカル設定を読み込む
for conf in "$ZDOTDIR/config.d/"*.zsh(N); do
  source "${conf}"
done

for func in "$ZDOTDIR/functions.d/"*.zsh(N); do
  source "${func}"
done

# ------------------------------------------------------------------------------
# mise (https://github.com/jdx/mise)
# ------------------------------------------------------------------------------

# mise activate は、実行したシェルの PATH と有効化の状態に応じた処理を先頭に出力する。
# キャッシュすると後から開くシェルの PATH が変わるため、共通の部分だけを残す
zsh-defer -a +1 +2 _evalcache sh -c 'mise activate zsh | sed -n "/^export MISE_SHELL=/,\$p"'

# ------------------------------------------------------------------------------
# direnv (https://github.com/direnv/direnv)
# ------------------------------------------------------------------------------

zsh-defer -a +1 +2 _evalcache direnv hook zsh

# HISTFILE を引き継いだ bash は、自分の履歴を同じファイルに書き込み、上限を超えた古い行も削る。
# 代入だけでは親プロセスから引き継いだ export が残るため、+x で外す
typeset +x HISTFILE="$ZDOTDIR/.zsh_history"
typeset +x HISTSIZE=50000
typeset +x SAVEHIST=50000
# 既定の ~/.bash_history をホーム直下に作らせないため、既定のままなら bash の履歴保存を止める
export PROMPT_COMMAND='[[ ${HISTFILE-} == ~/.bash_history ]] && unset HISTFILE'
setopt hist_ignore_all_dups
# hist_reduce_blanks は、補完が残す末尾の空白などをまとめて重複を減らす。複数行のコマンドでは
# \ で続けた行をつなげ、コメントも消してしまうので、1 行のときだけ使う
zshaddhistory() {
  [[ $1 == *$'\n'?* ]] && unsetopt hist_reduce_blanks || setopt hist_reduce_blanks
}
# zsh は終了時に履歴ファイルを書き直す。share_history だけだと、そのとき全件の実行時刻が消える
setopt extended_history
setopt hist_save_no_dups
# history / fc コマンド自体は履歴に残さない
setopt hist_no_store
# 履歴ファイルの読み書きを fcntl でロックする
# share_history + herdr の多ペイン同時書き込みでの破損を防ぐ
setopt hist_fcntl_lock
setopt no_beep

. $ZDOTDIR/functions.zsh

# ------------------------------------------------------------------------------
# Carapace (https://github.com/carapace-sh/carapace-bin)
# ------------------------------------------------------------------------------

# マルチシェル補完。Zim の completion モジュール (compinit) より後に初期化するため
# zsh-defer キュー末尾に追加。
# CARAPACE_BRIDGES に値があると、zsh が自分で補完できるコマンドまで登録され、Tab のたびに
# zsh や bash が起動する。環境の値がキャッシュに残らないよう、空にして渡す。
# sudo のように別のコマンドを引数に取るものは zsh の補完に任せる。carapace の補完は、
# 自分が知らないコマンドの引数を補完できない。
# PATH を変える行は除く。足される ~/.config/carapace/bin は自作の spec をコマンドとして
# 使うときにしか要らず、PATH が変わると mise が hook-env を実行し直す
zsh-defer -a +1 +2 _evalcache sh -c \
  'CARAPACE_BRIDGES= CARAPACE_EXCLUDES=env,nice,nohup,sudo,timeout,watch,xargs carapace _carapace zsh | sed "/export PATH=/d"'

# ------------------------------------------------------------------------------
# Claude Code (https://docs.anthropic.com/ja/docs/claude-code/overview)
# ------------------------------------------------------------------------------

# Claude Code は TERM_PROGRAM の許可リストでしか OSC 8 リンクを出さず、herdr は未掲載
# https://github.com/herdrdev/herdr/issues/4748
[[ "$TERM_PROGRAM" == herdr ]] && export FORCE_HYPERLINK=1

# herdr は画像を Kitty graphics でしか中継せず、設定の iterm ロゴは消える
[[ "$TERM_PROGRAM" == herdr ]] && alias fastfetch='fastfetch --logo-type kitty'

# ------------------------------------------------------------------------------
# ls
# ------------------------------------------------------------------------------

export LS_COLORS="$(< "$ZDOTDIR/ls-colors")"

# ------------------------------------------------------------------------------
# Starship (https://github.com/starship/starship)
# ------------------------------------------------------------------------------

source "$ZDOTDIR/starship-init.zsh"
# zsh-startup への切り替えと復帰では表示が変わらないため、Starship の再描画を省く
functions[starship_zle-keymap-select]='[[ $KEYMAP == zsh-startup || $1 == zsh-startup ]] || {'$functions[starship_zle-keymap-select]'}'

# ------------------------------------------------------------------------------
# tdf (https://github.com/itsjunetime/tdf)
# ------------------------------------------------------------------------------

# tdf が使う ratatui-image は TERM_PROGRAM に WezTerm/iTerm 等が含まれると
# capability クエリの結果より env からの推測を優先し iTerm2 プロトコルを選ぶ。
# tdf は Kitty 専用実装のため、その場合は画像シーケンスを一切出さずページが空になる
alias tdf='TERM_PROGRAM= tdf'

# ------------------------------------------------------------------------------
# WezTerm (https://github.com/wezterm/wezterm)
# ------------------------------------------------------------------------------

zsh-defer -a +1 +2 _evalcache wezterm shell-completion --shell zsh
[[ -n "${WEZTERM_PANE}" ]] && . $ZDOTDIR/wezterm-integration.sh

# ------------------------------------------------------------------------------
# zoxide (https://github.com/ajeetdsouza/zoxide)
# ------------------------------------------------------------------------------

export _ZO_FZF_OPTS="--no-sort --height 75% --reverse --margin=0,1 --exit-0 --select-1 --prompt=\"❯ \" --preview \"([[ -e {2..}/README.md ]] && bat --color=always --style=numbers --line-range=:50 {2..}/README.md) || eza --color=always --group-directories-first --oneline {2..}\""
zsh-defer -a +1 +2 _evalcache zoxide init zsh

zsh-defer -a +1 +2 -c 'zle -K main'

# 全遅延タスク完了後に1回だけ precmd フックの実行と prompt の再描画を行う (zsh-defer の既定動作)
# direnv は mise が PATH を丸ごと代入した後に動く必要があるため、最初の読み込みもここで行う。
# 承認の案内とエラーを見せるため stderr を捨てず、再描画で消えないよう zle -I で行を改める。
zsh-defer -2 -c '() { emulate -L zsh -o extended_glob; local f=((../)#.envrc(N)); (( $#f )) && zle -I }'

# ------------------------------------------------------------------------------
# Zsh Profiling
# ------------------------------------------------------------------------------

# if (which zprof > /dev/null) ;then
#   zprof | bat --language=zsh --style="grid"
# fi

{
  config,
  inputs,
  pkgs,
  ...
}: let
  inherit (config.tokyonight) style;
in {
  # 起動時の環境を持ち続ける長寿命プロセス (herdr サーバー等) では、環境変数に書いた
  # store パスが GC で消え、そこから起動した fzf などが読み込みに失敗する。
  # ~/.config の固定パスを経由させ、常に現行世代を指すようにする。
  # 配布ファイルは FZF_DEFAULT_OPTS を export するシェルスクリプトで、色以外の
  # オプションも含む。FZF_DEFAULT_OPTS_FILE はオプションしか読めないため --color だけ抜き出す
  xdg.configFile."fzf/colors.rc".source = pkgs.runCommand "fzf-tokyonight.rc" {} ''
    grep -o -- '--color=[^ ]*' ${inputs.tokyonight}/extras/fzf/tokyonight_${style}.sh > "$out"
    test -s "$out"
  '';

  # hunk 組み込みの tokyo-night はダーク用だけ。
  # hunk は表示設定をこのファイルに保存しようとするが、store への symlink は書けないので確認を出さない
  xdg.configFile."hunk/config.toml".source = (pkgs.formats.toml {}).generate "hunk-config.toml" {
    theme =
      if style == "day"
      then "github-light-default"
      else "tokyo-night";
    prompt_save_view_preferences = false;
  };

  home.sessionVariables = {
    FZF_DEFAULT_OPTS_FILE = "${config.xdg.configHome}/fzf/colors.rc";
    # glamour 組み込みの tokyo-night はダーク用だけ
    GLAMOUR_STYLE =
      if style == "day"
      then "light"
      else "tokyo-night";
  };
}

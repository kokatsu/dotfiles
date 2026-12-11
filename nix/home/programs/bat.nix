{
  config,
  pkgs,
  ...
}: let
  themeName = "tokyonight_${config.tokyonight.style}";
in {
  programs.bat = {
    enable = true;
    themes.${themeName}.src = config.tokyonightLib.tmTheme config.tokyonight.style;
    # pkl: bat は syntect 経由で .sublime-syntax のみ対応 (.tmLanguage は不可)。
    # Package Control "Pkl (Pickle)" の公式ソースから取得し、cache は自動再構築。
    syntaxes.pkl = {
      src = pkgs.fetchFromGitHub {
        owner = "serjan-nasredin";
        repo = "pkl.tmbundle";
        rev = "v0.0.6";
        hash = "sha256-w3iGJlyHyjve++H03gX7qYOEx7IVUeNUVFRE/AVq2L8=";
      };
      file = "syntaxes/Pkl.sublime-syntax";
    };
    config = {
      theme = themeName;
      italic-text = "always";
      paging = "never";
      map-syntax = [
        "PklProject:Pkl"
        "justfile:Makefile"
        "*.json5:JavaScript"
        "deno.lock:JSON"
        "*.tmTheme:XML"
        ".yamlfmt:YAML"
        "ripgreprc:Bourne Again Shell (bash)"
        "*.markdownlintignore:Git Ignore"
        ".psqlrc:SQL"
        "inputrc:INI"
        "btop.conf:INI"
        "*.theme:INI"
        "**/ghostty/config:INI"
        "**/ghostty/themes/*:INI"
      ];
    };
  };
}

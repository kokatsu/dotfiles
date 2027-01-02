{
  config,
  pkgs,
  ...
}: let
  flavor = config.catppuccin.flavor;
  paletteName = "catppuccin_${flavor}";
  palette = builtins.mapAttrs (_: color: color.hex) config.catppuccinLib.palettes.${flavor};
  # アイコンだけを color で塗り、本文は暗い背景に置く。
  # 両端は nf-ple-left_half_circle_thick と nf-ple-right_half_circle_thick
  pill = color: icon: body: "[](fg:${color})[${icon} ](fg:crust bg:${color})[${body}](fg:text bg:surface0)[](fg:surface0)";
in {
  # catppuccin/nix は生成済み TOML を評価時に読み込むため IFD が発生する。
  # 同じ palette を既存の純粋な Nix palette 定義から組み立てる。
  catppuccin.starship.enable = false;

  # init は Starship の実行パスを埋め込むため、パッケージと同じ世代で生成する。
  xdg.configFile."zsh/starship-init.zsh".source = pkgs.runCommand "starship-init.zsh" {} ''
    ${config.programs.starship.package}/bin/starship init zsh --print-full-init > "$out"
    ${pkgs.zsh}/bin/zsh -n "$out"
  '';

  programs.starship = {
    enable = true;
    settings = {
      # アイコン名: https://www.nerdfonts.com/cheat-sheet
      "$schema" = "https://starship.rs/config-schema.json";
      command_timeout = 1000;
      scan_timeout = 50;
      format = "$directory$git_branch$git_status$fill$status$cmd_duration$nix_shell$time$line_break$battery$jobs$character";
      directory = {
        truncation_symbol = "…/";
        truncate_to_repo = false;
        read_only = " "; # nf-fa-lock
        format = "${pill "blue" "" " $path$read_only"} "; # nf-fa-folder_open
      };
      git_branch.format = "${pill "mauve" "" " $branch(:$remote_branch)"} "; # nf-pl-branch
      git_status = {
        # 件数ごとに前へ空白を置き、ピルの末尾に余白を残さない
        conflicted = " !\${count}";
        ahead = " ↑\${count}";
        behind = " ↓\${count}";
        diverged = " ↑\${ahead_count} ↓\${behind_count}";
        untracked = " ?\${count}";
        stashed = " ≡\${count}";
        modified = " ~\${count}";
        staged = " +\${count}";
        renamed = " →\${count}";
        deleted = " -\${count}";
        format = "(${pill "peach" "±" "$all_status$ahead_behind"} )";
      };
      fill.symbol = " ";
      status = {
        disabled = false;
        format = "${pill "red" "✘" " $status( $signal_name)"} ";
      };
      cmd_duration = {
        min_time = 1000;
        format = "${pill "yellow" "" " $duration"} "; # nf-fa-hourglass_half
      };
      nix_shell.format = "${pill "sapphire" "" " $name"} "; # nf-linux-nixos
      time = {
        disabled = false;
        time_format = "%H:%M";
        format = pill "overlay1" "" " $time"; # nf-fa-clock
      };
      battery = {
        format = "[$symbol$percentage ]($style)";
        display = [
          {
            threshold = 20;
            style = "red";
          }
        ];
      };
      jobs = {
        number_threshold = 1;
        format = "[&$number ](peach)";
      };
      # 1 行目の先頭の U+E0B6 と ❯ / ❮ は copy-last-output.sh がプロンプトの目印に使う
      character = {
        success_symbol = "[❯](green)";
        error_symbol = "[❯](red)";
        vimcmd_symbol = "[❮](green)";
      };
      palette = paletteName;
      palettes.${paletteName} = palette;
    };
  };
}

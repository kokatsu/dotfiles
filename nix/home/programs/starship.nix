{
  config,
  pkgs,
  ...
}: let
  paletteName = "tokyonight_${config.tokyonight.style}";
  palette = builtins.mapAttrs (_: color: color.hex) config.tokyonightLib.palettes.${config.tokyonight.style};
in {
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
      format = "$directory$git_branch$git_metrics$git_status$fill$nix_shell$status$cmd_duration$time$line_break$battery$jobs$character";
      directory = {
        truncation_symbol = " "; # nf-fa-folder_open
        truncate_to_repo = false;
        home_symbol = " ~"; # nf-fa-home
        read_only = "  "; # nf-fa-lock
        # nf-ple-lower_right_triangle nf-ple-upper_left_triangle
        format = "[](fg:purple)[$path]($style)[$read_only]($read_only_style)[](fg:purple)";
        style = "bold fg:bg_highlight bg:purple";
        read_only_style = "bold fg:bg_highlight bg:purple";
      };
      git_branch = {
        symbol = " ";
        truncation_symbol = "";
        style = "bold fg:cyan bg:fg_gutter";
        # nf-ple-lower_right_triangle
        format = "[](fg:fg_gutter)[$symbol$branch(:$remote_branch)]($style)";
      };
      git_metrics = {
        disabled = false;
        added_style = "bold fg:green bg:fg_gutter";
        deleted_style = "bold fg:blue  bg:fg_gutter";
        # nf-md-slash_forward nf-md-plus_minus
        format = "[ 󰿟  ](fg:cyan bg:fg_gutter)[+$added]($added_style)[-$deleted]($deleted_style)";
      };
      git_status = {
        conflicted = "󰞇 "; # nf-md-sword_cross
        ahead = " × \${count} "; # nf-fa-cloud_arrow_up
        behind = " × \${count} "; # nf-fa-cloud_arrow_down
        diverged = " ×\${ahead_count}  ×\${behind_count} "; # nf-fa-cloud_arrow_up nf-fa-cloud_arrow_down
        untracked = "󰛑 ×\${count} "; # nf-md-eye_off_outline
        stashed = "󰛪 "; # nf-md-lock_pattern
        modified = "󰏫 ×\${count} "; # nf-md-pencil
        staged = "󰄴 ×\${count} "; # nf-md-checkbox_marked_circle_outline
        renamed = "󰁔 ×\${count} "; # nf-md-arrow_right
        deleted = "󰮘 ×\${count} "; # nf-md-file_remove
        style = "bold fg:red1 bg:fg_gutter";
        # nf-md-slash_forward nf-fa-file_arrow_up
        format = "[ 󰿟  ](fg:cyan bg:fg_gutter)[$all_status$ahead_behind]($style)[](fg:fg_gutter)";
      };
      fill = {
        symbol = " ";
      };
      nix_shell = {
        symbol = " "; # nf-linux-nixos
        format = "[$symbol$name  ](bold fg:blue1)";
      };
      status = {
        disabled = false;
        symbol = "󰅚 "; # nf-md-close_circle_outline
        format = "[$symbol$status( $signal_name)  ](fg:red)";
      };
      cmd_duration = {
        show_milliseconds = true;
        min_time = 100;
        format = "[󰞌 $duration  ](fg:yellow)"; # nf-md-timer_sand_full
      };
      time = {
        disabled = false;
        format = "[ $time](bold fg:comment)"; # nf-oct-clock
        time_format = "%T";
      };
      battery = {
        full_symbol = "  "; # nf-fa-battery_full
        charging_symbol = "  "; # nf-fa-plug
        discharging_symbol = "  "; # nf-fa-battery_half
        empty_symbol = "  "; # nf-fa-battery_empty
        unknown_symbol = "  "; # nf-fa-plug
        display = [
          {
            threshold = 100;
            style = "bold green";
          }
          {
            threshold = 50;
            style = "bold yellow";
          }
          {
            threshold = 20;
            style = "bold red";
          }
        ];
      };
      jobs = {
        symbol = " "; # nf-fa-gears
        number_threshold = 1;
        format = "[$symbol$number ]($style)";
        style = "bold fg:orange";
      };
      character = {
        success_symbol = "[](bold green)"; # nf-fa-check
        error_symbol = "[](bold red)"; # nf-fa-times
      };
      palette = paletteName;
      palettes.${paletteName} = palette;
    };
  };
}

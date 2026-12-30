{
  lib,
  username,
  ...
}: {
  # Nix設定 (Determinate Nix使用のため無効化)
  nix.enable = false;

  # Determinate Nix は追加設定を nix.custom.conf から読む。daemon は trusted-users
  # 以外がユーザー設定で足した substituter を無視するため、システム側で宣言する
  # (modules/home/nix.nix の Linux 向け設定と同じキャッシュ)。
  environment.etc."nix/nix.custom.conf".text = ''
    use-xdg-base-directories = true
    extra-substituters = https://kokatsu.cachix.org
    extra-trusted-public-keys = kokatsu.cachix.org-1:womBGQiv46ieMIq9Lll7fa06bN0CMKMjIEDIjvp8+rI=
  '';

  networking.applicationFirewall.enable = true;

  # homebrew と system.defaults の適用先。どちらも primaryUser が無いと assertion で落ちる
  system.primaryUser = username;

  # Homebrew (Nixで管理できないGUIアプリ用)
  homebrew = {
    enable = true;
    onActivation = {
      autoUpdate = true;
      cleanup = "uninstall";
      upgrade = true;
      # activation は sudo 経由で走るため、シェルの HOMEBREW_* は引き継がれない
      extraEnv = {
        HOMEBREW_NO_ENV_HINTS = "1";
        HOMEBREW_NO_UPDATE_REPORT_NEW = "1";
        # auto_updates な cask の更新はアプリ自身に任せる。brew が起動中の .app を
        # 差し替えると、Chrome は新規タブが真っ白になり、Rex はサーバーごと
        # 止められて全セッションが落ちる
        HOMEBREW_NO_UPGRADE_AUTO_UPDATES_CASKS = "1";
        # XDG_CONFIG_HOME も届かないので、brew がシェルと同じ trust.json を使うよう
        # 代わりに読む HOMEBREW_XDG_CONFIG_HOME を渡す (無いと ~/.homebrew に書く)
        HOMEBREW_XDG_CONFIG_HOME = "/Users/${username}/.config";
      };
    };
    # Homebrew 6.0 以降、非公式 tap は信頼が必須 (HOMEBREW_REQUIRE_TAP_TRUST が
    # デフォルト true)。`trusted = true` で Brewfile に `trusted: true` が出力され、
    # bundle がインラインで信頼を受け取る。これにより外部状態 (~/.config の
    # trust.json) に依存せず、ファイル消失による activation 失敗が起きない。
    taps = [
      {
        name = "vjeantet/tap";
        trusted = true;
      }
    ];
    brews = [
      # https://github.com/vjeantet/alerter
      "vjeantet/tap/alerter" # macOS通知 (Apple Silicon対応、terminal-notifierの後継)
    ];
    casks = [
      "clipy"
      "orbstack"
      "google-chrome"
      "google-japanese-ime"
      "karabiner-elements"
      "raycast"
      "rex-app"
      "wezterm@nightly"
    ];
  };

  system = {
    defaults = {
      NSGlobalDomain = {
        AppleShowAllExtensions = true;
        AppleShowAllFiles = true;
        InitialKeyRepeat = 15;
        KeyRepeat = 2;
      };

      dock = {
        autohide = true;
        show-recents = false;
        tilesize = 48;
      };

      finder = {
        AppleShowAllExtensions = true;
        ShowPathbar = true;
        FXPreferredViewStyle = "Nlsv"; # リスト表示
      };

      trackpad = {
        Clicking = true;
        TrackpadRightClick = true;
      };

      CustomUserPreferences = {
        # Rex の init.lua にはウィンドウ透過の設定が無い。非公開キーで、Rex は起動時に読む
        "com.superlogical.rex" = {
          "rex.developer-mode-enabled" = true;
          "Workspace.experiments.isAdvancedAppearanceEnabled" = true;
          "Workspace.usesAdvancedCustomization" = true;
          "Workspace.usesInactiveWindowStyles" = false;
          "Workspace.windowTransparencyPercent" = 30;
          "Workspace.windowBlurPercent" = 0;
        };

        # App Switcher (Command+Tab) を無効化
        # Raycast Switch Windows を代わりに使用
        "com.apple.symbolichotkeys" = {
          AppleSymbolicHotKeys = {
            # 60 = Ctrl+Space (前の入力ソースを選択)
            # herdr の prefix (ctrl+space) を OS が横取りするため無効化。
            # IME 切替には未使用 (61 = Ctrl+Opt+Space の入力メニューは残す)
            "60" = {
              enabled = false;
            };
            # 71 = Command+Tab (Move focus to active or next window)
            "71" = {
              enabled = false;
            };
          };
        };
      };
    };

    stateVersion = 5;
  };

  security = {
    # reattach は herdr / tmux などの端末マルチプレクサ内でも Touch ID を使うため
    pam.services.sudo_local = {
      touchIdAuth = true;
      reattach = true;
    };

    # sudo が NIX_SSL_CERT_FILE を消すと、root で動く git などの OpenSSL は
    # デフォルトプロファイルの古い CA バンドルに戻り、pki.caCertificateBlacklist が効かない
    sudo.extraConfig = ''
      Defaults:root,%admin env_keep+=NIX_SSL_CERT_FILE
    '';
  };

  # nix-darwin の既定は $HOME/.nix-profile を固定で含むが、
  # use-xdg-base-directories を有効にしているためユーザープロファイルはこちらにある。
  # PATH・TERMINFO_DIRS・XDG_*_DIRS・NIX_PROFILES はこの一覧から生成される。
  environment.profiles = lib.mkForce [
    "$HOME/.local/state/nix/profile"
    "/run/current-system/sw"
    "/nix/var/nix/profiles/default"
  ];
}

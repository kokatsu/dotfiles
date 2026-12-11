{config, ...}: let
  # Claude Code カスタムテーマ (2.1.118+): Tokyo Night の night、storm、day を
  # ~/.config/claude/themes/ に生成。`/theme` で "Tokyo Night"、"Tokyo Night Storm"、"Tokyo Night Day" のどれかを選択。
  # 注: diff 描画は起動時のテーマを握ったままで、switch してもファイルウォッチでは
  #     反映されない (2.1.246 で実測)。色を変えたら Claude Code の再起動が必要。
  mkClaudeTheme = style: let
    p = config.tokyonightLib.palettes.${style};
    themeBase =
      if style == "day"
      then "light"
      else "dark";
    # Claude Code は `rgb(r,g,b)` / `#rrggbb` / `ansi256(n)` / `ansi:<name>` を受理する
    # diff 系は行背景・単語背景ともに override が効く (2.1.246 で修正)
    # diffAddedWord/diffRemovedWord は前景色ではなく変更単語の「背景色」。
    blend = fg: bg: ratio: let
      c = (config.tokyonightLib.blend fg bg ratio).rgb;
    in "rgb(${toString c.r},${toString c.g},${toString c.b})";
    # dark の単語背景は base ブレンドを使わない。ブレンドは彩度を 10% 前後まで
    # 落として灰色に寄せるため、単語帯の文字と分離せず「白地に白文字」に見える。
    # なお単語帯の文字色はシンタックスハイライタ側の #f8f8f2 固定で、
    # custom theme の text は効かない (実測)。コントラストはこの値を基準に見る。
    # 灰色から遠ざけて彩度を上げ (satK)、その後まとめて暗くする (lightScale)。
    # 千分率の整数で扱い、Nix の整数除算だけで完結させる。
    vivid = fg: satK: lightScale: let
      r = fg.rgb.r;
      g = fg.rgb.g;
      b = fg.rgb.b;
      mx =
        if r >= g && r >= b
        then r
        else if g >= b
        then g
        else b;
      mn =
        if r <= g && r <= b
        then r
        else if g <= b
        then g
        else b;
      mid = (mx + mn) / 2;
      ch = c: let
        v = (mid * 1000 + (c - mid) * satK) * lightScale / 1000000;
      in
        if v < 0
        then 0
        else if v > 255
        then 255
        else v;
    in "rgb(${toString (ch r)},${toString (ch g)},${toString (ch b)})";
    # light は前景が暗い文字なので、明るい単語背景でも読める。ブレンドのままでよい。
    diffWord = fg:
      if themeBase == "light"
      then blend fg p.bg 25
      else vivid fg 2000 360;
  in
    builtins.toJSON {
      name =
        {
          night = "Tokyo Night";
          storm = "Tokyo Night Storm";
          day = "Tokyo Night Day";
        }
        .${
          style
        };
      base = themeBase;
      overrides = {
        diffAdded = p.diff_add.hex;
        diffRemoved = p.diff_delete.hex;
        diffAddedDimmed = blend p.diff_add p.bg 50;
        diffRemovedDimmed = blend p.diff_delete p.bg 50;

        text = p.fg.hex;
        inverseText = p.bg.hex;
        inactive = p.dark5.hex;
        # shimmer は元の色との差を小さくする。差が大きいと待機中の明滅が目に障る
        inactiveShimmer = blend p.fg_dark p.dark5 40;
        subtle = p.fg_gutter.hex;

        claude = p.orange.hex;
        claudeShimmer = p.yellow.hex;
        claudeBlue_FOR_SYSTEM_SPINNER = p.blue.hex;
        claudeBlueShimmer_FOR_SYSTEM_SPINNER = p.cyan.hex;

        autoAccept = p.magenta.hex;
        permission = p.blue.hex;
        permissionShimmer = p.cyan.hex;
        suggestion = p.blue.hex;
        remember = p.blue.hex;
        merged = p.magenta.hex;

        bashBorder = p.purple.hex;
        promptBorder = p.comment.hex;
        promptBorderShimmer = blend p.dark5 p.comment 70;

        planMode = p.teal.hex;
        ide = p.blue1.hex;
        fastMode = p.orange.hex;
        fastModeShimmer = p.yellow.hex;

        success = p.green.hex;
        error = p.red.hex;
        warning = p.yellow.hex;
        warningShimmer = p.yellow.hex;

        diffAddedWord = diffWord p.green;
        diffRemovedWord = diffWord p.red;

        userMessageBackground = p.bg_highlight.hex;
        userMessageBackgroundHover = p.fg_gutter.hex;
        messageActionsBackground = p.bg_dark.hex;
        selectionBg = p.bg_visual.hex;
        bashMessageBackgroundColor = p.bg_highlight.hex;
        memoryBackgroundColor = p.bg_highlight.hex;

        red_FOR_SUBAGENTS_ONLY = p.red.hex;
        blue_FOR_SUBAGENTS_ONLY = p.blue.hex;
        green_FOR_SUBAGENTS_ONLY = p.green.hex;
        yellow_FOR_SUBAGENTS_ONLY = p.yellow.hex;
        purple_FOR_SUBAGENTS_ONLY = p.magenta.hex;
        orange_FOR_SUBAGENTS_ONLY = p.orange.hex;
        pink_FOR_SUBAGENTS_ONLY = p.magenta2.hex;
        cyan_FOR_SUBAGENTS_ONLY = p.cyan.hex;

        briefLabelYou = p.blue1.hex;
        briefLabelClaude = p.orange.hex;

        rate_limit_fill = p.blue.hex;
        rate_limit_empty = p.fg_gutter.hex;

        rainbow_red = p.red.hex;
        rainbow_orange = p.orange.hex;
        rainbow_yellow = p.yellow.hex;
        rainbow_green = p.green.hex;
        rainbow_blue = p.blue.hex;
        rainbow_indigo = p.purple.hex;
        rainbow_violet = p.magenta.hex;

        rainbow_red_shimmer = p.red1.hex;
        rainbow_orange_shimmer = p.yellow.hex;
        rainbow_yellow_shimmer = p.yellow.hex;
        rainbow_green_shimmer = p.green1.hex;
        rainbow_blue_shimmer = p.blue1.hex;
        rainbow_indigo_shimmer = p.purple.hex;
        rainbow_violet_shimmer = p.magenta2.hex;
      };
    };
in {
  home.file = builtins.listToAttrs (map (style: {
    name = ".config/claude/themes/tokyonight-${style}.json";
    value = {text = mkClaudeTheme style;};
  }) ["night" "storm" "day"]);
}

---@diagnostic disable-next-line: assign-type-mismatch
local wezterm = require('wezterm') ---@type Wezterm
package.path = wezterm.config_dir .. '/?.lua;' .. package.path
local platform = require('platform')

local is_windows = platform.is_windows
local is_mac = platform.is_mac

local config = wezterm.config_builder()

config.check_for_updates = false
config.warn_about_missing_glyphs = false
config.audible_bell = 'Disabled'
config.disable_default_key_bindings = true
config.scrollback_lines = 10000
-- PlemolJP を先頭に置くのは、ステータスバーのアイコンを 1 つのフォントから揃えて
-- 取るため。cod-claude / cod-openai は Nerd Fonts 3.5.1 で入ったグリフで、
-- インストール済みの日本語 Nerd Font のうち対応しているのは PlemolJP だけ。
-- UDEV Gothic を先頭にするとこの 2 つだけが後方の PlemolJP まで落ち、フォール
-- バックの自動スケーリングで一段小さくなって cod-github と大きさが揃わない。
-- 3:5 幅で日本語も持つのでセル幅は変わらない (実測: ASCII 8、日本語 14)
config.font = wezterm.font_with_fallback({
  'PlemolJP35 Console NF',
  'UDEV Gothic 35NFLG',
  'Firge35Nerd Console',
  'HackGen35 Console NF',
})
config.line_height = 1.2
config.tab_bar_at_bottom = true
config.tab_max_width = 32
config.use_dead_keys = false
config.use_fancy_tab_bar = false
config.window_decorations = 'RESIZE'
config.window_padding = { left = '1cell', right = '1cell', top = '0.5cell', bottom = 0 }

-- https://stackoverflow.com/questions/78738575/how-to-maximize-wezterm-on-startup
wezterm.on('gui-startup', function(cmd)
  local spawn_cmd = cmd or {}
  if (is_windows or is_mac) and not spawn_cmd.args then
    -- herdr を常時ハブとして自動起動（明示的にコマンド指定が無い場合のみ）。
    -- argsを明示指定するとWezTermのデフォルトログインシェル起動処理がバイパスされるため、
    -- herdr(nix profile)のPATHを通すためにzsh -lでラップする
    spawn_cmd.args = { '/bin/zsh', '-l', '-c', '"$HOME/.config/herdr/scripts/herdr-client.sh"' }
  end
  local _, _, window = wezterm.mux.spawn_window(spawn_cmd)
  window:gui_window():maximize()
end)

local format = require('format')
format.apply()

local colors = require('colors')
colors.apply_to_config(config)

-- ファイルパスをクリックしてnvimで開く
-- https://zenn.dev/yashikota/articles/5e1f240d10d852
config.hyperlink_rules = wezterm.default_hyperlink_rules()
table.insert(config.hyperlink_rules, 1, {
  regex = [[(\.?[\w/][\w/\.-]*\.\w+)(:\d+)?(:\d+)?]],
  format = 'editor://$PWD/$1$2$3',
})

wezterm.on('open-uri', function(window, pane, uri)
  local path = nil

  if uri:find('^editor://') then
    path = uri:gsub('^editor://', '')
  elseif uri:find('^file://') then
    path = uri:gsub('^file://', '')
  end

  if path then
    -- herdr 配下では WezTerm から見える cwd が herdr クライアントのものになるため、
    -- 相対パスの解決は open-in-nvim.sh (フォーカス中の herdr ペインの cwd を使う) に任せる
    -- HERDR_CLIENT は herdr-client.sh が立てる。Windows の WezTerm からは WSL 内の
    -- プロセス名が見えないため、プロセス名での判定は macOS でしか効かない
    local in_herdr = pane:get_user_vars().HERDR_CLIENT == '1'
      or (pane:get_foreground_process_name() or ''):match('herdr$') ~= nil
    local marked_path = uri:match('^editor://%$PWD/(.*)$')
    if marked_path then
      path = marked_path
      if not in_herdr and not path:match('^/') then
        local cwd_uri = pane:get_current_working_dir()
        if cwd_uri and cwd_uri.file_path then
          local cwd = cwd_uri.file_path --[[@as string]]
          path = cwd .. (cwd:match('/$') and '' or '/') .. path
        end
      end
    end

    local file, line = path:match('^(.-):(%d+):%d+$')
    if not file then
      file, line = path:match('^(.-):(%d+)$')
    end
    if not file then
      file = path
    end
    if uri:find('^file://') then
      file = file:gsub('%%(%x%x)', function(hex)
        return string.char(tonumber(hex, 16))
      end)
    end

    local function herdr_script_args(p, script_args)
      local args = {
        '/bin/zsh',
        '-l',
        '-c',
        '"$HOME/.config/terminal/scripts/open-in-nvim.sh" "$@"',
        'open-in-nvim',
      }
      for _, arg in ipairs(script_args) do
        table.insert(args, arg)
      end
      if platform.is_wsl_domain(p) then
        args = platform.wsl_args(p, args)
      end
      return args
    end

    if file:match('%.html?$') then
      if in_herdr and not file:match('^/') then
        local ok, stdout, stderr = wezterm.run_child_process(herdr_script_args(pane, { '--resolve-only', file }))
        if not ok or not stdout:match('^/') then
          wezterm.log_error('open-in-nvim: ' .. stderr)
          return false
        end
        file = stdout:gsub('\n$', '')
      end
      local opener
      if platform.is_wsl_domain(pane) then
        -- WezTerm が Windows ホスト + WSL ペイン
        opener = platform.wsl_args(pane, { 'wslview', file })
      elseif platform.is_wsl_host then
        -- WezTerm 自身が WSL 内で動作（wslview が cmd.exe 経由で Windows 既定ブラウザを開く）
        opener = { 'wslview', file }
      elseif is_mac then
        opener = { 'open', file }
      elseif is_windows then
        opener = { 'explorer.exe', file }
      else
        opener = { 'xdg-open', file }
      end
      wezterm.background_child_process(opener)
      return false
    end

    local function choice_label(action, detail)
      return wezterm.format({
        ---@diagnostic disable-next-line: missing-fields
        { Attribute = { Intensity = 'Bold' } },
        { Text = action .. '  ' },
        'ResetAttributes',
        { Foreground = { AnsiColor = 'Grey' } },
        { Text = detail },
      })
    end

    local choices = {}
    local description = 'Enter: 新規タブで開く / Esc: キャンセル'
    -- 確認画面の間にフォーカスが移っても開くファイルと開き先が変わらないよう、ここで確定した値を使い続ける
    local target
    if in_herdr then
      -- 同じタブの nvim がちょうど 1 つならそこで開き、確認画面を出さない
      local ok, stdout, stderr =
        wezterm.run_child_process(herdr_script_args(pane, { '--existing-only', file, line or '' }))
      if ok then
        return false
      end
      local lines = wezterm.split_by_newlines(stdout)
      local abs, cwd, workspace = (lines[1] or ''):match('^([^\t]+)\t([^\t]+)\t([^\t]+)$')
      if not abs then
        wezterm.log_error('open-in-nvim: ' .. stderr)
        return false
      end
      target = { file = abs, cwd = cwd, workspace = workspace }
      for i = 2, #lines do
        local socket, label = lines[i]:match('^([^\t]+)\t(.+)$')
        if socket then
          table.insert(choices, { id = socket, label = choice_label('この nvim で開く', label) })
        end
      end
      description = #choices > 0 and '同じタブに nvim が複数あります  Enter: 開く / Esc: キャンセル'
        or '同じタブの nvim で開けなかったため、新規タブで開きます  Enter: 開く / Esc: キャンセル'
    end
    table.insert(choices, { id = 'new-tab', label = choice_label('新規タブで開く', path) })

    window:perform_action(
      ---@diagnostic disable-next-line: missing-fields
      wezterm.action.InputSelector({
        title = 'nvim で開く',
        description = description,
        choices = choices,
        action = wezterm.action_callback(function(win, p, id, _)
          if id and in_herdr then
            local args = id == 'new-tab' and { '--new-tab' } or { '--server', id }
            for _, arg in ipairs({ '--cwd', target.cwd, '--workspace', target.workspace, target.file, line or '' }) do
              table.insert(args, arg)
            end
            wezterm.background_child_process(herdr_script_args(p, args))
          elseif id == 'new-tab' then
            local args = { '/bin/zsh', '-l', '-c', 'exec nvim "$@"', 'nvim' }
            if line then
              table.insert(args, '+' .. line)
            end
            table.insert(args, '--')
            table.insert(args, file)
            win:perform_action(
              wezterm.action.SpawnCommandInNewTab({
                args = args,
              }),
              p
            )
          end
        end),
      }),
      pane
    )
    return false
  end
end)

config.mouse_bindings = {
  -- シングルクリック: Claude Code実行中はコピーしない（誤コピー防止）
  {
    event = { Up = { streak = 1, button = 'Left' } },
    mods = 'NONE',
    action = wezterm.action_callback(function(window, pane)
      if pane:get_user_vars().IS_CLAUDE == '1' then
        return
      end
      window:perform_action(wezterm.action.CompleteSelection('ClipboardAndPrimarySelection'), pane)
    end),
  },
  -- ダブルクリック: Claude Code実行中はコピー、通常時はリンクを開く
  {
    event = { Up = { streak = 2, button = 'Left' } },
    mods = 'NONE',
    action = wezterm.action_callback(function(window, pane)
      if pane:get_user_vars().IS_CLAUDE == '1' then
        window:perform_action(wezterm.action.CompleteSelection('ClipboardAndPrimarySelection'), pane)
      else
        window:perform_action(wezterm.action.OpenLinkAtMouseCursor, pane)
      end
    end),
  },
  -- Shift+ダブルクリック: アプリ側のマウスキャプチャをバイパスしてリンクを開く（Claude Code 内で使用）
  {
    event = { Up = { streak = 2, button = 'Left' } },
    mods = 'SHIFT',
    action = wezterm.action.OpenLinkAtMouseCursor,
  },
}

if is_windows or is_mac then
  config.front_end = 'WebGpu'
  config.font_size = 14

  local keybinds = require('keybinds')
  config.keys = is_windows and keybinds.windows_keys or keybinds.darwin_keys
  config.key_tables = keybinds.key_tables

  local background = require('background')
  background.apply_to_keys(config.keys)
  config.background = background.default_background

  if is_windows then
    require('windows').apply_to_config(config)
  else
    config.window_background_opacity = 0.75
    -- OptionキーをAlt/Metaとして扱う（IME入力時は除く）
    config.send_composed_key_when_right_alt_is_pressed = false
  end
end

return config

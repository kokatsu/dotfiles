--# selene: allow(undefined_variable) -- rex は Rex が注入するグローバル
-- Herdr
rex.bind('alt+j', 'pane.focus', { direction = 'down' })
rex.bind('alt+h', 'pane.focus', { direction = 'left' })
rex.bind('alt+l', 'pane.focus', { direction = 'right' })
rex.bind('alt+k', 'pane.focus', { direction = 'up' })
-- Rex turns these into other keys by default; Neovim and zsh bind the arrows themselves
rex.unbind('alt+left')
rex.unbind('alt+right')
rex.bind('alt+shift+right', 'client.tab.move', { direction = 'forward' })
rex.bind('alt+shift+left', 'client.tab.move', { direction = 'backward' })
rex.bind('ctrl+space>t', 'client.tab.new')
rex.bind('alt+shift+l', 'client.tab.next')
rex.bind('ctrl+space>n', 'client.tab.next')
rex.bind('alt+shift+j', 'session.next')
rex.bind('alt+shift+h', 'client.tab.previous')
rex.bind('ctrl+space>p', 'client.tab.previous')
rex.bind('alt+shift+k', 'session.previous')
rex.bind('ctrl+alt+shift+down', 'pane.resize', { direction = 'down' })
rex.bind('ctrl+alt+shift+left', 'pane.resize', { direction = 'left' })
rex.bind('ctrl+alt+shift+right', 'pane.resize', { direction = 'right' })
rex.bind('ctrl+alt+shift+up', 'pane.resize', { direction = 'up' })
rex.bind('ctrl+space>shift+b', 'client.sidebar.toggle')
rex.bind('ctrl+space>[', 'pane.copy_mode.enter')
rex.bind('ctrl+space>shift+c', 'pane.copy')
rex.bind('ctrl+space>shift+1', 'pane.move_to_new_tab')
rex.bind('ctrl+space>g', 'pane.go_to')
rex.bind('ctrl+space>v', 'pane.split.right')
rex.bind('ctrl+space>-', 'pane.split.down')
rex.bind('ctrl+space>z', 'pane.zoom')
rex.bind('ctrl+space>tab', 'pane.focus_next')
rex.bind('ctrl+space>shift+tab', 'pane.focus_previous')
rex.bind('ctrl+space>shift+p', 'pane.rename')
rex.bind('ctrl+space>shift+t', 'client.tab.rename')
rex.bind('ctrl+space>shift+x', 'client.tab.close')
rex.bind('ctrl+space>shift+n', 'session.new')
rex.bind('ctrl+space>shift+w', 'session.rename')
rex.bind('ctrl+space>shift+d', 'session.close')
rex.bind('ctrl+space>shift+r', 'client.config.reload')
rex.bind('ctrl+space>w', 'session.switch')
rex.bind('ctrl+space>s', 'client.settings')
-- Sessions live on the Rex server, so closing the window leaves their processes running like Herdr's detach
rex.bind('ctrl+space>shift+q', 'client.window.close')
-- Rex has no jump to the pane that last notified; its activity list in the sidebar is the nearest
rex.bind('ctrl+space>o', 'client.sidebar.activity.toggle')
for i = 1, 9 do
  rex.bind('ctrl+space>' .. i, 'client.tab.goto', { index = i })
end

local function focused_cwd(ctx)
  local r = rex.block.call('com.superlogical.terminal', 'process', { block_id = ctx.block_id })
  return r and r.foreground and r.foreground.cwd
end

-- terminal/scripts/lib.sh reads these to act on the pane the key was pressed in
local function origin_command(ctx, cwd, argv)
  return { 'env', 'REX_ORIGIN_BLOCK=' .. ctx.block_id, 'REX_ORIGIN_CWD=' .. (cwd or ''), unpack(argv) }
end

local scripts = os.getenv('HOME') .. '/.config/terminal/scripts/'
local rex_scripts = os.getenv('HOME') .. '/.config/rex/scripts/'

-- The client hands the focus of a closed popup to the last pane of the layout, not to the one it opened from.
-- Focusing the origin while the popup is still open keeps it there once the popup closes
local refocus = '"$@"; status=$?; rex focus -s "$REX_ORIGIN_BLOCK" "$REX_ORIGIN_BLOCK"; exit $status'

local function popup(name, title, key, argv)
  rex.action({
    name = name,
    title = title,
    category = 'Popup',
    run = function(ctx)
      local cwd = focused_cwd(ctx)
      local _, err = rex.session.new_layer({
        bounds = { 0.05, 0.05, 0.9, 0.9 },
        focus = true,
        layout = rex.layout.block({
          flavor = 'com.superlogical.terminal.shell',
          options = { command = origin_command(ctx, cwd, { '/bin/sh', '-c', refocus, 'sh', unpack(argv) }), cwd = cwd },
        }),
      })
      if err ~= nil then
        error(err, 0)
      end
    end,
  })
  rex.bind(key, name)
end

popup('lazygit', 'Lazygit', 'ctrl+space>l', { 'lazygit' })
popup('yazi', 'Yazi', 'ctrl+space>alt+y', { 'yazi' })
popup(
  'agent_path_pick',
  'エージェントのパスを選んでコピー / 開く',
  'ctrl+space>alt+o',
  { scripts .. 'pick-agent-path.sh' }
)
popup(
  'agent_edit_pick',
  'エージェントが編集したファイルを選んでコピー / 開く',
  'ctrl+space>alt+p',
  { scripts .. 'pick-agent-path.sh', '--edited' }
)
popup('edit_scrollback', '画面と履歴を Neovim で開く', 'ctrl+space>e', {
  '/bin/zsh',
  '-c',
  'f=$(mktemp) && trap \'rm -f -- "$f"\' EXIT && rex capture -b "$REX_ORIGIN_BLOCK" --unwrap --trim >"$f" && nvim + "$f"',
})
popup('prompt_pick', '定型プロンプトを選んで送信', 'ctrl+space>m', { scripts .. 'prompt-pick.sh' })
popup(
  'copy_claude_response',
  'Claude Code: 応答を選んでコピー',
  'ctrl+space>shift+y',
  { scripts .. 'copy-claude-response.sh' }
)

-- rex.exec in a config action gets only the system PATH, without rex or the Nix profile, so go through a login shell
local function login_command(ctx, cwd, argv)
  return origin_command(ctx, cwd, { '/bin/zsh', '-l', '-c', '"$@"', 'zsh', unpack(argv) })
end

-- For scripts that need no terminal of their own
local function script(name, title, key, argv)
  rex.action({
    name = name,
    title = title,
    category = 'Script',
    run = function(ctx)
      local cwd = focused_cwd(ctx)
      local _, err = rex.exec.start(login_command(ctx, cwd, argv), { cwd = cwd, detach = true })
      if err ~= nil then
        error(err, 0)
      end
    end,
  })
  rex.bind(key, name)
end

script(
  'copy_last_output',
  '直前のコマンドと出力をコピー',
  'ctrl+space>y',
  { scripts .. 'copy-last-output.sh' }
)
script(
  'agent_new',
  'エージェントの会話をリセット',
  'ctrl+space>c',
  { scripts .. 'send-agent-command.sh', 'new' }
)
script('agent_quit', 'エージェントを終了', 'ctrl+space>q', { scripts .. 'send-agent-command.sh', 'quit' })
-- pane.insert_photo inserts from the Photos library, not the clipboard
script(
  'paste_clipboard_image',
  'クリップボードの画像を保存してパスを挿入',
  'ctrl+space>alt+v',
  { scripts .. 'paste-clipboard-image.sh' }
)
script('status_open', '異常のあるサービスの Statuspage を開く', 'alt+i', { scripts .. 'status-open.sh' })

local function exec(argv, opts)
  local r, err = rex.exec(argv, opts)
  if r == nil then
    error(err, 0)
  end
  if not r.ok then
    error(r.stderr ~= '' and r.stderr or (argv[1] .. ' が失敗しました'), 0)
  end
  return r.stdout
end

-- rex.ui.pick rejects longer lists, and prompts over 524288 bytes as JSON; the difference is left for the other fields
local max_pick_items = 2000
local max_pick_bytes = 520000

-- Rex sends a string item as both id and title, and JSON escapes take up to 6 bytes per character
local function pick_item_bytes(item)
  local _, escaped = item:gsub('[%c"\\<>&]', '')
  return 2 * (#item + 5 * escaped) + 21
end

local function quick_select(name, title, key, argv)
  rex.action({
    name = name,
    title = title,
    category = 'Quick Select',
    run = function(ctx)
      local items, bytes = {}, 0
      -- Newest first, so the limits drop the oldest; one too long to fit does not hide those after it
      for line in exec(login_command(ctx, nil, argv), { timeout = 10 }):gmatch('[^\n]+') do
        local size = pick_item_bytes(line)
        if #items < max_pick_items and bytes + size <= max_pick_bytes then
          table.insert(items, line)
          bytes = bytes + size
        end
      end
      if #items == 0 then
        error('コピーできる候補がありません', 0)
      end
      local choice, why, detail = rex.ui.pick({ title = title, placeholder = '候補を絞り込む', items = items })
      if choice == nil then
        if why ~= 'cancelled' and why ~= 'timeout' then
          error('候補を表示できません: ' .. (detail or why), 0)
        end
        return
      end
      -- Without a UTF-8 locale pbcopy empties the clipboard when given non-ASCII text
      exec({ '/usr/bin/pbcopy' }, { stdin = choice, env = { LC_CTYPE = 'UTF-8' }, timeout = 5 })
    end,
  })
  rex.bind(key, name)
end

quick_select(
  'quick_select',
  '画面の URL やパスを選んでコピー',
  'ctrl+shift+q',
  { rex_scripts .. 'quick-select.sh' }
)
-- Karabiner turns Ctrl+Shift+R into F18 in terminals: the Japanese input method takes Ctrl+Shift+R for reconversion
quick_select(
  'quick_select_resume',
  '画面の再開コマンドを選んでコピー',
  'f18',
  { rex_scripts .. 'quick-select.sh', '--resume' }
)

local function call(method, params)
  local r, err = rex.call(method, params)
  if r == nil then
    error(err, 0)
  end
  return r
end

-- pane.send_key with ctrl+space reaches the program as nothing; the server's key event sends NUL
rex.action({
  name = 'send_ctrl_space',
  title = 'Ctrl+Space をペインに送る',
  run = function(ctx)
    call('block.event', {
      session_id = ctx.session_id,
      block_id = ctx.block_id,
      event = { type = 'key', payload = { key = 'space', mods = 'ctrl', text = '' } },
    })
  end,
})
rex.bind('ctrl+space>ctrl+space', 'send_ctrl_space')

local function focused_block(session_id)
  local view = call('session.view', { session_id = session_id })
  for _, window in ipairs(view.windows) do
    if window.window_id == view.active_window_id then
      return window.focused_block_id
    end
  end
end

local function swap(key, direction)
  local name = 'swap_pane_' .. direction
  rex.action({
    name = name,
    title = 'Swap Pane ' .. direction,
    category = 'Layout',
    run = function(ctx)
      call('session.focus_direction', { session_id = ctx.session_id, direction = direction })
      local other = focused_block(ctx.session_id)
      if other == nil or other == ctx.block_id then
        return
      end
      call('session.swap_blocks', { session_id = ctx.session_id, block_id = ctx.block_id, other_block_id = other })
      call('session.focus_block', { session_id = ctx.session_id, block_id = ctx.block_id })
    end,
  })
  rex.bind('ctrl+space>shift+' .. key, name)
end

for key, direction in pairs({ h = 'left', j = 'down', k = 'up', l = 'right' }) do
  swap(key, direction)
end

rex.action({
  name = 'last_pane',
  title = 'Last Pane',
  category = 'Layout',
  run = function(ctx)
    call('focus_history.reverse', { session_id = ctx.session_id })
  end,
})
rex.bind('ctrl+space>space', 'last_pane')

-- nvim sidebar: one nvim per window. Hiding detaches the block instead of closing it,
-- so buffers survive. A detached block has no window, so the label carries the window ID
rex.action({
  name = 'nvim_sidebar_toggle',
  title = 'nvim サイドバーの表示を切り替え',
  category = 'Layout',
  run = function(ctx)
    local blocks = call('session.list_blocks', { session_id = ctx.session_id }).blocks
    local window_id, sidebar
    for _, block in ipairs(blocks) do
      if block.block_id == ctx.block_id then
        window_id = block.window_id
      end
    end
    if window_id == nil then
      error('ウィンドウに置かれたペインから実行してください', 0)
    end
    local label = 'nvim ' .. window_id:sub(-8)
    for _, block in ipairs(blocks) do
      if block.label == label then
        sidebar = block.block_id
        -- One moved to another window with pane.move_to_new_tab comes back here instead of being hidden there
        if block.placement == 'placed' and block.window_id == window_id then
          call('session.detach_block', { session_id = ctx.session_id, block_id = sidebar })
          return
        end
      end
    end
    if sidebar == nil then
      sidebar = call('session.new_block', {
        session_id = ctx.session_id,
        flavor = 'com.superlogical.terminal.shell',
        label = label,
        options = { command = { 'nvim' }, cwd = focused_cwd(ctx) },
      }).block_id
    end
    call('session.move_block', { session_id = ctx.session_id, block_id = sidebar, anchor_block_id = ctx.block_id })
    call('session.focus_block', { session_id = ctx.session_id, block_id = sidebar })
  end,
})
rex.bind('ctrl+space>alt+e', 'nvim_sidebar_toggle')

-- Sessions stand in for Herdr workspaces, in session.list order
local function sessions()
  return call('session.list', {}).sessions
end

-- Selecting only the session keeps the client on its current tab, even when the block is in another
local function show(session_id, window_id, block_id)
  rex.client.queue('session.select', { session_id = session_id, window_id = window_id })
  call('session.focus_block', { session_id = session_id, block_id = block_id })
end

-- Blocks whose program reports status to Rex (OSC 7501), the way Herdr lists agents across workspaces
local function agents()
  local list = {}
  for _, s in ipairs(sessions()) do
    -- A session the client is not attached to cannot be viewed, and the client cannot show it either
    local view = rex.call('session.view', { session_id = s.session_id }) or { windows = {} }
    for _, window in ipairs(view.windows) do
      for _, layer in ipairs(window.layers) do
        for _, block in ipairs(layer.blocks) do
          if block.creator_name == 'com.superlogical.terminal' then
            local r = rex.block.call('com.superlogical.terminal', 'program_status', { block_id = block.block_id })
            local rec = r and (r.records or {})[1]
            if rec then
              table.insert(list, {
                session_id = s.session_id,
                window_id = window.window_id,
                block_id = block.block_id,
                state = rec.state,
              })
            end
          end
        end
      end
    end
  end
  return list
end

rex.action({
  name = 'focus_agent',
  title = 'Focus Agent',
  category = 'Agent',
  args = { index = 'number' },
  run = function(_, args)
    local a = agents()[args.index]
    if a then
      show(a.session_id, a.window_id, a.block_id)
    end
  end,
})

-- After the focused pane in agent order, wrapping around
rex.action({
  name = 'focus_next_blocked_agent',
  title = '次の blocked エージェントへ移動',
  category = 'Agent',
  run = function(ctx)
    local list = agents()
    local current = 0
    for i, a in ipairs(list) do
      if a.block_id == ctx.block_id then
        current = i
      end
    end
    for offset = 1, #list do
      local a = list[(current + offset - 1) % #list + 1]
      if a.state == 'blocked' then
        show(a.session_id, a.window_id, a.block_id)
        return
      end
    end
    error('blocked のエージェントはありません', 0)
  end,
})
rex.bind('ctrl+space>b', 'focus_next_blocked_agent')

rex.action({
  name = 'switch_session',
  title = 'Switch Session',
  category = 'Session',
  args = { index = 'number' },
  run = function(_, args)
    local s = sessions()[args.index]
    if s then
      rex.client.queue('session.select', { session_id = s.session_id })
    end
  end,
})

for i = 1, 9 do
  rex.bind('alt+' .. i, 'focus_agent', { index = i })
  rex.bind('ctrl+space>alt+' .. i, 'switch_session', { index = i })
end

rex.action({
  name = 'close_pane',
  title = 'Close Pane',
  run = function(ctx)
    -- Queued pane.close did nothing when run from a key, so close the block on the server instead
    local _, err = rex.call('block.close', { session_id = ctx.session_id, block_id = ctx.block_id, undoable = true })
    if err ~= nil then
      error(err, 0)
    end
  end,
})
rex.bind('ctrl+space>x', 'close_pane')
-- Same key as reopening a closed tab in browsers; Karabiner keeps the default shift+cmd+t from reaching Rex
rex.bind('ctrl+shift+t', 'session.undo_close')

local function shell(cwd)
  return rex.layout.block({ flavor = 'com.superlogical.terminal.shell', options = { cwd = cwd } })
end

local function count_blocks(node)
  if node.block_id then
    return 1
  end
  return count_blocks(node.before) + count_blocks(node.after)
end

local function contains(node, block_id)
  if node.block_id then
    return node.block_id == block_id
  end
  return contains(node.before, block_id) or contains(node.after, block_id)
end

local function is_pair(node, direction)
  return node.direction == direction and node.before.block_id ~= nil and node.after.block_id ~= nil
end

local function flatten(node)
  local s = node.split
  if s == nil then
    return node
  end
  return { split_id = s.split_id, direction = s.direction, before = flatten(s.before), after = flatten(s.after) }
end

local function tiled_layout(block_id)
  local view, err = rex.session.view({})
  if view == nil then
    error(err, 0)
  end
  for _, window in ipairs(view.windows) do
    for _, layer in ipairs(window.layers) do
      local root = layer.kind == 'tiled' and flatten(layer.layout)
      if root and contains(root, block_id) then
        if window.zoomed_block_id then
          error('ズーム中のタブにはレイアウトを適用できません', 0)
        end
        return root
      end
    end
  end
  error('フォーカス中のペインが見つかりません', 0)
end

local function split(anchor_id, direction, side, ratio, layout)
  local r, err = rex.session.new_split({
    anchor_id = anchor_id,
    direction = direction,
    side = side,
    ratio = ratio,
    layout = layout,
  })
  if r == nil then
    error(err, 0)
  end
end

-- Rex starts shells through login(1), so the child is login and an idle shell shows up only as the foreground process.
-- ^X^A<agent> runs the _rex-start-agent widget in zsh/.zshrc, which stashes any draft before starting the agent
local function start_agents(targets)
  local failures = {}
  for _, t in ipairs(targets) do
    local block_id, agent = t[1], t[2]
    local p, err = rex.block.call('com.superlogical.terminal', 'process', { block_id = block_id })
    if p == nil then
      table.insert(failures, agent .. ': ' .. err)
    elseif p.foreground and p.foreground.name == 'zsh' then
      local _, werr =
        rex.block.call('com.superlogical.terminal', 'write', { block_id = block_id, data = '\24\1' .. agent })
      if werr then
        table.insert(failures, agent .. ': ' .. werr)
      end
    end
  end
  if #failures > 0 then
    error('エージェントを起動できませんでした: ' .. table.concat(failures, ', '), 0)
  end
end

-- ┌──────┬──────┐
-- │      │claude│
-- ├──────┼──────┤
-- │ (1/4)│codex │
-- └──────┴──────┘
rex.action({
  name = 'four_pane_layout',
  title = '4ペイン作業レイアウト',
  category = 'Layout',
  run = function(ctx)
    local root = tiled_layout(ctx.block_id)
    local n = count_blocks(root)
    if n == 4 and root.direction == 'horizontal' and is_pair(root.after, 'vertical') then
      start_agents({ { root.after.before.block_id, 'claude' }, { root.after.after.block_id, 'codex' } })
      return
    end
    if n ~= 1 then
      error(
        ('1ペイン、または右列が上下分割された4ペインで実行してください (現在: %dペイン)'):format(
          n
        ),
        0
      )
    end
    local cwd = focused_cwd(ctx)
    split(ctx.block_id, 'horizontal', 'after', 0.5, rex.layout.vertical(0.5, shell(cwd), shell(cwd)))
    split(ctx.block_id, 'vertical', 'after', 0.75, shell(cwd))
  end,
})
-- Karabiner turns the JIS ¥ key into Option+¥ while the ABC input source is active
rex.bind('ctrl+space>[IntlYen]', 'four_pane_layout')
rex.bind('ctrl+space>alt+[IntlYen]', 'four_pane_layout')

-- ┌─────────────┐
-- │   claude    │
-- ├──────┬──────┤
-- │shell │codex │
-- └──────┴──────┘
rex.action({
  name = 'wide_top_layout',
  title = '3ペイン作業レイアウト (上を全幅)',
  category = 'Layout',
  run = function(ctx)
    local root = tiled_layout(ctx.block_id)
    local n = count_blocks(root)
    if n == 3 and root.direction == 'vertical' and root.before.block_id and is_pair(root.after, 'horizontal') then
      start_agents({ { root.before.block_id, 'claude' }, { root.after.after.block_id, 'codex' } })
      return
    end
    if n ~= 1 then
      error(
        ('1ペイン、または上段全幅の3ペインで実行してください (現在: %dペイン)'):format(n),
        0
      )
    end
    local cwd = focused_cwd(ctx)
    split(ctx.block_id, 'vertical', 'after', 0.65, rex.layout.horizontal(0.5, shell(cwd), shell(cwd)))
  end,
})
rex.bind('ctrl+space>up', 'wide_top_layout')

-- One side gets a new full-height pane; the existing pane, or the existing top/bottom pair, keeps its processes
rex.action({
  name = 'three_pane_layout',
  title = '3ペイン作業レイアウト',
  category = 'Layout',
  args = { full_height = 'string' },
  run = function(ctx, args)
    local new_side = ({ left = 'before', right = 'after' })[args.full_height]
    if new_side == nil then
      error('full_height は left か right です', 0)
    end
    local root = tiled_layout(ctx.block_id)
    local n = count_blocks(root)
    local cwd = focused_cwd(ctx)
    if n == 1 then
      split(ctx.block_id, 'horizontal', new_side, 0.5, shell(cwd))
      split(ctx.block_id, 'vertical', 'after', 0.5, shell(cwd))
    elseif n == 2 and is_pair(root, 'vertical') then
      split(root.split_id, 'horizontal', new_side, 0.5, shell(cwd))
    else
      local current = (n == 2 and root.direction == 'horizontal') and '左右2分割' or (n .. 'ペイン')
      error(('1ペイン、または上下2分割のタブで実行してください (現在: %s)'):format(current), 0)
    end
  end,
})
rex.bind('ctrl+space>left', 'three_pane_layout', { full_height = 'left' })
rex.bind('ctrl+space>right', 'three_pane_layout', { full_height = 'right' })

-- `dffy rex install` would write its own loader here; Home Manager places the plugin, so load it by hand
local home = os.getenv('HOME')
dofile(home .. '/.config/rex/plugins/dffy/init.lua').setup({
  bin = home .. '/.local/state/nix/profile/bin/dffy',
  review = { command = 'pr', title = 'Pull Requests' },
})
rex.bind('ctrl+space>d', 'dffy_toggle')

-- WezTerm
rex.bind('shift+enter', 'pane.send_key', { key = 'ctrl+j' })
rex.bind('ctrl+shift+c', 'pane.send_key', { key = 'ctrl+c' })
rex.bind('ctrl+v', 'pane.paste')
rex.bind('ctrl+shift+n', 'client.window.new')
rex.bind('ctrl+;', 'client.font.increase')
rex.bind('ctrl+-', 'client.font.decrease')
-- The : key on a JIS keyboard
rex.bind('ctrl+[Quote]', 'client.font.reset')
rex.bind('ctrl+backspace', 'pane.send_key', { key = 'ctrl+w' })
rex.bind('ctrl+shift+x', 'pane.copy_mode.enter')
-- Rex moves tabs with these by default, and WezTerm changes the background opacity
rex.unbind('ctrl+shift+up')
rex.unbind('ctrl+shift+down')
rex.bind('ctrl+shift+f', 'client.find.open')
rex.bind('ctrl+shift+l', 'client.diagnostics')
rex.bind('ctrl+shift+p', 'client.palette.toggle')

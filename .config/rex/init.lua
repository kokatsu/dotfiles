--# selene: allow(undefined_variable) -- rex は Rex が注入するグローバル
-- Herdr
rex.bind('ctrl+space>ctrl+space', 'pane.send_key', { key = 'ctrl+space' })
rex.bind('alt+down', 'pane.focus', { direction = 'down' })
rex.bind('alt+left', 'pane.focus', { direction = 'left' })
rex.bind('alt+right', 'pane.focus', { direction = 'right' })
rex.bind('alt+up', 'pane.focus', { direction = 'up' })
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
rex.bind('ctrl+space>shift+down', 'pane.move', { direction = 'down' })
rex.bind('ctrl+space>shift+left', 'pane.move', { direction = 'left' })
rex.bind('ctrl+space>shift+right', 'pane.move', { direction = 'right' })
rex.bind('ctrl+space>shift+up', 'pane.move', { direction = 'up' })
rex.bind('ctrl+space>shift+b', 'client.sidebar.toggle')
rex.bind('ctrl+space>[', 'pane.copy_mode.enter')
rex.bind('ctrl+space>shift+1', 'pane.move_to_new_tab')
rex.bind('ctrl+space>k', 'pane.go_to')
rex.bind('ctrl+space>b', 'pane.view_activity')
rex.bind('ctrl+space>alt+c', 'pane.insert_path')
rex.bind('ctrl+space>alt+v', 'pane.insert_photo')

local function focused_cwd(ctx)
  local r = rex.block.call('com.superlogical.terminal', 'process', { block_id = ctx.block_id })
  return r and r.foreground and r.foreground.cwd
end

local function popup(name, title, key, argv)
  rex.action({
    name = name,
    title = title,
    category = 'Popup',
    run = function(ctx)
      local cwd = focused_cwd(ctx)
      -- herdr/scripts/path-send-yazi.sh reads these to send paths back to the pane that opened the popup
      local command = { 'env', 'REX_ORIGIN_BLOCK=' .. ctx.block_id, 'REX_ORIGIN_CWD=' .. (cwd or ''), unpack(argv) }
      local _, err = rex.session.new_layer({
        bounds = { 0.05, 0.05, 0.9, 0.9 },
        focus = true,
        layout = rex.layout.block({
          flavor = 'com.superlogical.terminal.shell',
          options = { command = command, cwd = cwd },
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

-- Any program reporting status to Rex (OSC 7501) counts, even idle: Claude Code reports idle right after a turn ends.
-- A program that reports nothing, such as a plain shell, closes at once
local function confirm_if_agent(block_id)
  local r, err = rex.block.call('com.superlogical.terminal', 'program_status', { block_id = block_id })
  if r == nil then
    error(err, 0)
  end
  local rec = (r.records or {})[1]
  if rec == nil then
    return true
  end
  local ok = rex.ui.pick({
    title = (rec.app or 'A program') .. ' is ' .. rec.state .. '. Close this pane?',
    items = { { id = 'yes', title = 'Close' }, { id = 'no', title = 'Cancel' } },
  })
  return ok == 'yes'
end

rex.action({
  name = 'close_pane_confirm',
  title = 'Close Pane (Confirm If Agent Running)',
  run = function(ctx)
    local d, err = rex.session.describe_block({ block_id = ctx.block_id })
    if d == nil then
      error(err, 0)
    end
    if d.block.creator_name == 'com.superlogical.terminal' and not confirm_if_agent(ctx.block_id) then
      return
    end
    -- Queued pane.close did nothing when run from a key, so close the block on the server instead
    local _, cerr = rex.call('block.close', { session_id = ctx.session_id, block_id = ctx.block_id, undoable = true })
    if cerr ~= nil then
      error(cerr, 0)
    end
  end,
})
rex.bind('ctrl+space>x', 'close_pane_confirm')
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

-- WezTerm
rex.bind('shift+enter', 'pane.send_key', { key = 'ctrl+j' })
rex.bind('ctrl+shift+c', 'pane.send_key', { key = 'ctrl+c' })
rex.bind('ctrl+v', 'pane.paste')
rex.bind('ctrl+shift+n', 'client.window.new')
rex.bind('ctrl+left', 'pane.send_key', { key = 'alt+b' })
rex.bind('ctrl+right', 'pane.send_key', { key = 'alt+f' })
rex.bind('ctrl+;', 'client.font.increase')
rex.bind('ctrl+-', 'client.font.decrease')
rex.bind('ctrl+shift+;', 'client.font.reset')
rex.bind('ctrl+backspace', 'pane.send_key', { key = 'ctrl+w' })
rex.bind('ctrl+shift+x', 'pane.copy_mode.enter')
rex.bind('ctrl+shift+f', 'client.find.open')
rex.bind('ctrl+shift+l', 'client.diagnostics')
rex.bind('ctrl+shift+p', 'client.palette.toggle')

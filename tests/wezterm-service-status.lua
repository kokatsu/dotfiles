-- format.lua の update-status が描くサービス状態のアイコン色を、パレットの名前で 1 行ずつ出す。
-- test-status-watch.sh が status-watch の書いたキャッシュを読ませるために使う。
-- Run: HOME=<キャッシュを ~/.cache/status-watch に置いた家> nvim --headless --clean -l tests/wezterm-service-status.lua <format.lua> <現在時刻>
local format_path, now = arg[1], tonumber(arg[2])
---@diagnostic disable-next-line: duplicate-set-field
-- selene: allow(incorrect_standard_library_use)
os.time = function()
  return now
end

-- WezTerm は Lua 5.4 で utf8 を持つが、nvim の LuaJIT にはない
-- selene: allow(unscoped_variables)
utf8 = utf8 or {
  char = function(code)
    return vim.fn.nr2char(code)
  end,
}

local handlers = {}
package.loaded.wezterm = {
  nerdfonts = {},
  GLOBAL = {},
  json_parse = vim.json.decode,
  on = function(event, fn)
    handlers[event] = fn
  end,
  format = function(parts)
    return parts
  end,
}
package.loaded.colors = {
  palette = setmetatable({}, {
    __index = function(_, name)
      return name
    end,
  }),
}
package.loaded.platform = { is_mac = true }
dofile(format_path).apply()

local right
handlers['update-status']({
  set_left_status = function() end,
  set_right_status = function(_, parts)
    right = parts
  end,
})

local labels = {
  [utf8.char(0xec82) .. ' '] = 'Claude',
  [utf8.char(0xec81) .. ' '] = 'OpenAI',
  [utf8.char(0xea84) .. ' '] = 'GitHub',
}
for i = 2, #right do
  local label = labels[right[i].Text]
  if label and right[i - 1].Foreground then
    print(label .. ' ' .. right[i - 1].Foreground.Color)
  end
end

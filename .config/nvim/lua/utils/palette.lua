local M = {}

-- tokyonight が読み込めない --clean 起動 (テスト) でも trailspace が使う色
local clean_palette = { red = '#f7768e' }

local function env_or(name, fallback)
  local value = vim.env[name]
  return value ~= nil and value ~= '' and value or fallback
end

function M.style()
  return env_or('TOKYONIGHT_STYLE', 'night')
end

function M.get()
  local ok, colors = pcall(require, 'tokyonight.colors')
  return ok and colors.setup({ style = M.style() }) or clean_palette
end

return M

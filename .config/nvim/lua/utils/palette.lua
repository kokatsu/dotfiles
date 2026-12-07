local M = {}

-- catppuccin が読み込めない --clean 起動 (テスト) でも trailspace が使う色
local clean_palette = { red = '#f38ba8' }

local function env_or(name, fallback)
  local value = vim.env[name]
  return value ~= nil and value ~= '' and value or fallback
end

function M.flavor()
  return env_or('CATPPUCCIN_FLAVOR', 'mocha')
end

function M.get()
  local ok, palettes = pcall(require, 'catppuccin.palettes')
  return ok and palettes.get_palette() or clean_palette
end

return M

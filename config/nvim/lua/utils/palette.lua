local M = {}

local function env_or(name, fallback)
  local value = vim.env[name]
  return value ~= nil and value ~= '' and value or fallback
end

function M.flavor()
  return env_or('CATPPUCCIN_FLAVOR', 'mocha')
end

return M

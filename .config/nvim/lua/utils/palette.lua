local M = {}

local function env_or(name, fallback)
  local value = vim.env[name]
  return value ~= nil and value ~= '' and value or fallback
end

function M.style()
  return env_or('TOKYONIGHT_STYLE', 'night')
end

return M

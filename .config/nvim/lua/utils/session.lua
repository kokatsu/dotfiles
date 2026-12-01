-- mini.sessions のセッション名 (mini.lua の自動保存と dashboard の復元で共有)

local M = {}

---@return string
function M.name()
  return 'cwd-' .. vim.fn.sha256(vim.fn.getcwd())
end

return M

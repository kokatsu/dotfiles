---@type vim.lsp.Config
local denols_config = {
  root_dir = require('utils.typescript_root')('deno'),
}

return denols_config

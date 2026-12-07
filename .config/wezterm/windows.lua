---@diagnostic disable-next-line: assign-type-mismatch
local wezterm = require('wezterm') ---@type Wezterm

local M = {}

M.apply_to_config = function(config)
  ---@type WslDomain[]
  local wsl_domains = wezterm.default_wsl_domains()
  for _, dom in ipairs(wsl_domains) do
    dom.default_cwd = '~'
  end
  config.wsl_domains = wsl_domains
  config.default_domain = wsl_domains[1].name
  config.set_environment_variables = {
    WSLENV = 'WEZTERM_PANE',
  }
end

return M

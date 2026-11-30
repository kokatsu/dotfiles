local M = {}

M.opts = {
  -- Nix のラッパーが LG_CONFIG_FILE を上書きするため、Snacks が生成した設定は読み込まれない
  configure = false,
  win = {
    position = 'float',
  },
}

return M

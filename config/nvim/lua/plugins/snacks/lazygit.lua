local M = {}

M.opts = {
  -- Nix のラッパーが LG_CONFIG_FILE を上書きするため、Snacks が生成した設定は読み込まれない
  configure = false,
  win = {
    position = 'float',
    -- terminal から <esc><esc> を引き継ぐと、lazygit に届く Esc が最大で timeoutlen だけ遅れる
    keys = { term_double_escape = false },
  },
}

return M

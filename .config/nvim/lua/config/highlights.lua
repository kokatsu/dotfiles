-- ハイライト設定 (style 非依存のもの; style 連動は tokyonight.nvim の on_highlights へ)

vim.api.nvim_set_hl(0, 'SnacksPicker', { bg = 'NONE' })
vim.api.nvim_set_hl(0, 'SnacksPickerBorder', { bg = 'NONE' })
vim.api.nvim_set_hl(0, 'SnacksPickerInput', { bg = 'NONE' })
vim.api.nvim_set_hl(0, 'SnacksPickerInputBorder', { bg = 'NONE' })

-- コードブロック内テキストの前景色をクリア（injection ハイライトを優先）
vim.api.nvim_set_hl(0, '@markup.raw.block', { fg = 'NONE' })

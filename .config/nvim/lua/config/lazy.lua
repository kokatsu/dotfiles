local lazypath = vim.fn.stdpath('data') .. '/nix-plugins/lazy.nvim'
vim.opt.rtp:prepend(lazypath)

-- Make sure to setup `mapleader` and `maplocalleader` before
-- loading lazy.nvim so that mappings are correct.
vim.g.mapleader = ' '
vim.g.maplocalleader = '\\'

local palette = require('utils.palette')

require('lazy').setup({
  spec = {
    require('plugins.ui.barbar'),
    require('plugins.editor.blink'),
    require('plugins.ui.catppuccin'),
    require('plugins.ui.colorizer'),
    require('plugins.git.difftastic'),
    require('plugins.editor.fff'),
    require('plugins.git.gitsigns'),
    require('plugins.lang.lazydev'),
    require('plugins.ui.lualine'),
    require('plugins.editor.mini'),
    require('plugins.lang.moonbit'),
    require('plugins.ui.noice'),
    require('plugins.editor.nvim-autopairs'),
    require('plugins.lang.nvim-lspconfig'),
    require('plugins.editor.nvim-treesitter'),
    require('plugins.editor.nvim-treesitter-textobjects'),
    require('plugins.lang.pkl-neovim'),
    require('plugins.lang.rustaceanvim'),
    require('plugins.snacks'),
    require('plugins.lang.typescript-tools'),
    require('plugins.ui.which-key'),
  },
  install = { colorscheme = { 'catppuccin-' .. palette.flavor() } },
  -- Nix store files share an mtime, so same-size edits can reuse stale bytecode.
  performance = { cache = { enabled = false } },
  checker = { enabled = true },
})

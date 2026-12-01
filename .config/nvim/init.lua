-- trust と shada は永続化し、LSP ログだけをユーザー専用の一時領域に置く。
require('vim.lsp.log')._set_filename(vim.fs.joinpath(vim.fn.stdpath('run'), 'nvim-lsp.log'))

require('config.lazy')
require('config.options')
require('config.keymaps')
require('config.autocmds')
require('config.highlights')

vim.cmd('packadd nvim.undotree')

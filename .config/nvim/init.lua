local run_dir = vim.fn.stdpath('run')
if vim.fn.isdirectory(run_dir) == 1 then
  require('vim.lsp.log')._set_filename(vim.fs.joinpath(run_dir, 'nvim-lsp.log'))
end

require('config.lazy')
require('config.options')
require('config.keymaps')
require('config.autocmds')
require('config.highlights')

vim.cmd('packadd nvim.undotree')

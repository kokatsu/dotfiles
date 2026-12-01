-- Detect Deno scripts by shebang and set buffer variable for LSP

vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufNewFile' }, {
  group = vim.api.nvim_create_augroup('deno_shebang_filetype', { clear = true }),
  pattern = '*',
  callback = function(args)
    if require('utils.shebang')(args.buf) == 'deno' then
      vim.b[args.buf].is_deno = true
      -- denols 自体は vim.lsp.enable('denols') と after/lsp/denols.lua の is_deno 分岐が起動する
      vim.bo[args.buf].filetype = 'typescript'
    end
  end,
})

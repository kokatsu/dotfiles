vim.opt_local.formatoptions:append('ro')
vim.opt_local.breakindent = true
vim.opt_local.breakindentopt = 'list:-1'
vim.opt_local.formatlistpat = [[^\s*\%(\d\+[.)]\|[-*+]\)\s\+\%(\[[ xX]\]\s\+\)\?]]

-- リスト記号を継続する comments のままだと gq / gw / J が項目どうしを結合するため、入力中だけ切り替える
local default_comments = vim.bo.comments
local list_comments = 'b:- [ ],b:-,b:*,b:+,n:>'
local buf = vim.api.nvim_get_current_buf()
local group = vim.api.nvim_create_augroup('markdown_list_continuation', { clear = false })
vim.api.nvim_clear_autocmds({ group = group, buffer = buf })
vim.api.nvim_create_autocmd('ModeChanged', {
  group = group,
  buffer = buf,
  callback = function()
    vim.bo[buf].comments = vim.fn.mode() == 'i' and list_comments or default_comments
  end,
})
-- o / O は Insert モードに入る前に行を作る
for _, key in ipairs({ 'o', 'O' }) do
  vim.keymap.set('n', key, function()
    vim.bo.comments = list_comments
    return key
  end, { buffer = true, expr = true })
end

local function toggle_checkbox()
  local line = vim.api.nvim_get_current_line()
  if line:match('%- %[x%]') then
    line = line:gsub('%- %[x%]', '- [ ]', 1)
  elseif line:match('%- %[ %]') then
    line = line:gsub('%- %[ %]', '- [x]', 1)
  else
    return
  end
  vim.api.nvim_set_current_line(line)
end

vim.keymap.set('n', '<leader>tx', toggle_checkbox, { buffer = true, desc = 'Toggle checkbox' })

-- @block.outer は段落やリストにも一致する
vim.keymap.set('n', ']e', function()
  require('nvim-treesitter-textobjects.move').goto_next_start('@block.inner', 'textobjects')
end, { buffer = true, desc = 'Next code block' })
vim.keymap.set('n', '[e', function()
  require('nvim-treesitter-textobjects.move').goto_previous_start('@block.inner', 'textobjects')
end, { buffer = true, desc = 'Previous code block' })

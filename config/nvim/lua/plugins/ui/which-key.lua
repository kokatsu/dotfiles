-- https://github.com/folke/which-key.nvim

return {
  'folke/which-key.nvim',
  event = 'VeryLazy',
  opts = {
    preset = 'helix',
    spec = {
      { '<leader>b', group = 'buffer' },
      { '<leader>c', group = 'code/lsp' },
      { '<leader>g', group = 'git' },
      { '<leader>h', group = 'git hunk' },
      { '<leader>l', group = 'language' },
      { '<leader>p', group = 'profiler' },
      { '<leader>s', group = 'picker resume' },
      { '<leader>t', group = 'toggle' },
      { '<leader>y', group = 'yank' },
      { '[', group = 'prev' },
      { ']', group = 'next' },
      { 's', group = 'surround' },
      { 'g', group = 'goto' },
    },
  },
  keys = {
    {
      '<leader>?',
      function()
        require('which-key').show({ global = false })
      end,
      desc = 'Buffer Local Keymaps (which-key)',
    },
  },
}

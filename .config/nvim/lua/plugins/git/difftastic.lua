-- https://github.com/clabby/difftastic.nvim

return {
  'clabby/difftastic.nvim',
  dependencies = {
    'MunifTanjim/nui.nvim',
    'folke/snacks.nvim',
  },
  cmd = { 'Difft', 'DifftClose', 'DifftPick', 'DifftPickRange' },
  keys = {
    { '<leader>gd', '<cmd>Difft<cr>', desc = 'Diff (working tree)' },
    { '<leader>gD', '<cmd>Difft main..HEAD<cr>', desc = 'Diff vs main' },
    { '<leader>gH', '<cmd>DifftPick<cr>', desc = 'Pick revision' },
    { '<leader>gq', '<cmd>DifftClose<cr>', desc = 'Close Diff' },
  },
  opts = {
    vcs = 'git',
    snacks_picker = { enabled = true },
  },
  main = 'difftastic-nvim',
}

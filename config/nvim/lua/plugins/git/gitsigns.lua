-- https://github.com/lewis6991/gitsigns.nvim

return {
  'lewis6991/gitsigns.nvim',
  -- barbar (lazy = false) の dependency として起動時に読み込まれるため event は指定しない
  config = function()
    require('gitsigns').setup({
      signs = {
        delete = { text = '_' },
        topdelete = { text = '‾' },
      },
      signs_staged = {
        delete = { text = '_' },
        topdelete = { text = '‾' },
      },
      numhl = true,
      current_line_blame = true,
      current_line_blame_formatter = '<author>, <author_time:%R> - <summary>',
      on_attach = function(bufnr)
        local gitsigns = require('gitsigns')

        local function map(mode, l, r, opts)
          opts = opts or {}
          opts.buffer = bufnr
          vim.keymap.set(mode, l, r, opts)
        end

        map('n', ']g', function()
          if vim.wo.diff then
            return vim.cmd.normal({ ']c', bang = true })
          else
            gitsigns.nav_hunk('next')
          end
        end, { desc = 'Next Git Hunk' })
        map('n', '[g', function()
          if vim.wo.diff then
            return vim.cmd.normal({ '[c', bang = true })
          else
            gitsigns.nav_hunk('prev')
          end
        end, { desc = 'Previous Git Hunk' })
        map('n', ']G', function()
          gitsigns.nav_hunk('last')
        end, { desc = 'Last Git Hunk' })
        map('n', '[G', function()
          gitsigns.nav_hunk('first')
        end, { desc = 'First Git Hunk' })

        map('n', '<leader>B', function()
          gitsigns.blame_line({ full = true })
        end, { desc = 'Git Blame Line' })

        map('n', '<leader>hp', gitsigns.preview_hunk, { desc = 'Preview Hunk' })
        map('n', '<leader>hs', gitsigns.stage_hunk, { desc = 'Stage / Unstage Hunk' })
        map('n', '<leader>hr', gitsigns.reset_hunk, { desc = 'Discard Hunk Changes' })
        map('x', '<leader>hs', function()
          gitsigns.stage_hunk({ vim.fn.line('.'), vim.fn.line('v') })
        end, { desc = 'Stage / Unstage Selected Lines' })
        map('x', '<leader>hr', function()
          gitsigns.reset_hunk({ vim.fn.line('.'), vim.fn.line('v') })
        end, { desc = 'Discard Selected Changes' })
        map({ 'o', 'x' }, 'ih', gitsigns.select_hunk, { desc = 'Git Hunk' })
      end,
    })
  end,
}

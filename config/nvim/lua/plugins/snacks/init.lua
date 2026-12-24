-- https://github.com/folke/snacks.nvim

local bookmarks = require('plugins.snacks.bookmarks')
local dashboard = require('plugins.snacks.dashboard')
local explorer = require('plugins.snacks.explorer')
local indent = require('plugins.snacks.indent')
local lazygit = require('plugins.snacks.lazygit')
local picker = require('plugins.snacks.picker')
local terminal = require('plugins.snacks.terminal')

return {
  'folke/snacks.nvim',
  priority = 1000,
  lazy = false,
  ---@type snacks.Config
  opts = {
    ---@class snacks.bigfile.Config
    bigfile = {},
    -- opts に載っているモジュールだけが有効化されるため、既定設定のまま使う場合も空テーブルを置く
    ---@class snacks.image.Config
    image = {},
    ---@class snacks.notifier.Config
    notifier = {},
    styles = {
      notification = {
        -- Normal の背景が透明だと snacks が wo.winblend を 0 に上書きするため、その後に呼ばれる on_win で設定する
        on_win = function(win)
          vim.wo[win.win].winblend = 80
        end,
      },
    },
    ---@class snacks.quickfile.Config
    quickfile = {},
    ---@class snacks.words.Config
    words = {},
    ---@class snacks.explorer.Config
    explorer = explorer.opts,
    ---@class snacks.lazygit.Config
    lazygit = lazygit.opts,
    ---@class snacks.picker.Config
    picker = picker.opts,
    ---@class snacks.terminal.Config
    terminal = terminal.opts,
    ---@class snacks.dashboard.Config
    dashboard = dashboard.opts,
    indent = indent.opts,
  },
  config = function(_, opts)
    table.insert(require('snacks.image.terminal').envs(), {
      name = 'rex',
      terminal = 'rex',
      supported = true,
      placeholders = true,
    })
    require('snacks').setup(opts)
  end,
  keys = {
    {
      '<leader>pp',
      function()
        Snacks.toggle.profiler():toggle()
      end,
      desc = 'Toggle Profiler',
    },
    {
      '<leader>f',
      picker.smart_action,
      desc = 'Smart Find Files',
    },
    {
      '<leader>e',
      explorer.action,
      desc = 'File Explorer',
    },
    {
      '<leader>/',
      picker.grep_action,
      desc = 'Grep',
    },
    {
      '<leader>\\',
      picker.grep_ft_action,
      desc = 'Grep (File Type)',
    },
    {
      '<leader>sr',
      function()
        Snacks.picker.resume()
      end,
      desc = 'Resume Last Picker',
    },
    {
      '<leader>sg',
      function()
        Snacks.picker.resume({ source = 'grep' })
      end,
      desc = 'Resume Grep',
    },
    {
      '<C-\\>',
      function()
        Snacks.lazygit()
      end,
      desc = 'Lazygit',
    },
    {
      '<leader>T',
      function()
        Snacks.terminal()
      end,
      desc = 'Terminal',
    },
    {
      '<leader>cD',
      function()
        Snacks.picker.diagnostics()
      end,
      desc = 'Diagnostics in Workspace',
    },
    {
      '<leader>bb',
      function()
        Snacks.picker.buffers()
      end,
      desc = 'Buffers',
    },
    {
      '<leader>m',
      bookmarks.action,
      desc = 'Bookmarks',
    },
    {
      '<leader>gf',
      function()
        Snacks.picker.git_diff()
      end,
      desc = 'Git Diff (Files)',
    },
    {
      '<leader>gs',
      function()
        Snacks.picker.git_status()
      end,
      desc = 'Git Status',
    },
    {
      '<leader>gl',
      function()
        Snacks.picker.git_log()
      end,
      desc = 'Git Log',
    },
    {
      '<leader>gL',
      function()
        Snacks.picker.git_log_file()
      end,
      desc = 'Git Log (Current File)',
    },
    {
      '<leader>gc',
      function()
        Snacks.picker.git_log_line()
      end,
      desc = 'Git Log (Current Line)',
    },
    {
      '<leader>gb',
      function()
        Snacks.picker.git_branches()
      end,
      desc = 'Git Branches',
    },
    {
      '<leader>go',
      function()
        Snacks.gitbrowse()
      end,
      desc = 'Git Browse',
      mode = { 'n', 'v' },
    },
    {
      '<leader>ps',
      function()
        Snacks.profiler.scratch()
      end,
      desc = 'Profiler Scratch',
    },
    {
      '<leader>ci',
      function()
        Snacks.picker.lsp_incoming_calls()
      end,
      desc = 'Incoming Calls',
    },
    {
      '<leader>co',
      function()
        Snacks.picker.lsp_outgoing_calls()
      end,
      desc = 'Outgoing Calls',
    },
    {
      '<leader>k',
      function()
        Snacks.picker.keymaps()
      end,
      desc = 'Search Keymaps',
    },
    {
      '<leader>n',
      function()
        Snacks.notifier.show_history()
      end,
      desc = 'Notification History',
    },
    {
      ']]',
      function()
        Snacks.words.jump(1, true)
      end,
      desc = 'Next Reference',
    },
    {
      '[[',
      function()
        Snacks.words.jump(-1, true)
      end,
      desc = 'Prev Reference',
    },
    {
      '<leader>bd',
      function()
        Snacks.bufdelete()
      end,
      desc = 'Delete Buffer',
    },
    {
      '<leader>bo',
      function()
        Snacks.bufdelete.other()
      end,
      desc = 'Delete Other Buffers',
    },
  },
}

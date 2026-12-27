-- https://github.com/folke/noice.nvim

return {
  'folke/noice.nvim',
  event = 'VeryLazy',
  dependencies = {
    'MunifTanjim/nui.nvim',
  },
  opts = {
    lsp = {
      override = {
        ['vim.lsp.util.convert_input_to_markdown_lines'] = true,
      },
      progress = {
        throttle = 1000 / 30,
      },
    },
    notify = { enabled = false },
    presets = {
      command_palette = true,
      lsp_doc_border = true,
    },
    views = {
      cmdline_popup = {
        position = { row = '50%', col = '50%' },
        size = { width = 60, height = 'auto' },
      },
      mini = {
        win_options = {
          winblend = 0,
        },
      },
    },
    routes = {
      {
        view = 'notify',
        filter = { event = 'msg_showmode' },
      },
      {
        filter = {
          event = 'msg_show',
          min_height = 10,
        },
        view = 'split',
      },
      -- noice の既定の経路は :! の出力と終了コードを拾わず、どこにも表示しない
      -- https://github.com/folke/noice.nvim/pull/1098
      {
        filter = {
          event = 'msg_show',
          kind = { 'shell_out', 'shell_err', 'shell_ret' },
        },
        view = 'notify',
        opts = { merge = true, title = 'Shell' },
      },
    },
  },
  config = function(_, opts)
    local msg = require('noice.ui.msg')
    local on_show = msg.on_show
    -- noice は直前と同じ内容の msg_show を捨てるので、同じエラーや確認の質問が 2 回目から出ない
    -- https://github.com/folke/noice.nvim/issues/1238
    msg.on_show = function(event, kind, ...)
      require('noice.ui.state').clear('msg_show')
      on_show(event, kind, ...)
      if msg.is_error(kind) then
        -- snacks は id が同じ通知を更新するので、内容を id にすると同じエラーが積み重ならない
        msg.last.opts.id = msg.last:content()
      end
    end
    require('noice').setup(opts)
  end,
}

-- https://github.com/nvim-mini/mini.nvim

return {
  'nvim-mini/mini.nvim',
  version = '*',
  event = 'VeryLazy',
  config = function()
    require('mini.surround').setup({
      custom_surroundings = {
        c = {
          input = { '```%w*\n().-\n()```' },
          output = function()
            local lang = vim.fn.input('Language: ')
            return { left = '```' .. lang .. '\n', right = '\n```' }
          end,
        },
      },
    })

    -- mini.align: テキスト揃え（ga でトリガー）
    require('mini.align').setup()

    -- mini.splitjoin: 1行 ↔ 複数行の切り替え（gS でトリガー）
    require('mini.splitjoin').setup()

    -- 既定の <M-hjkl> は Herdr と Rex がペインの移動に使う
    require('mini.move').setup({
      mappings = {
        left = '<M-Left>',
        right = '<M-Right>',
        down = '<M-Down>',
        up = '<M-Up>',
        line_left = '<M-Left>',
        line_right = '<M-Right>',
        line_down = '<M-Down>',
        line_up = '<M-Up>',
      },
    })
    require('mini.trailspace').setup()

    -- mini.ai: テキストオブジェクト拡張
    local ai = require('mini.ai')
    local gen_spec = ai.gen_spec
    ai.setup({
      n_lines = 500,
      custom_textobjects = {
        f = gen_spec.treesitter({ a = '@function.outer', i = '@function.inner' }),
        c = gen_spec.treesitter({ a = '@class.outer', i = '@class.inner' }),
        -- 'a' は built-in の argument textobject と競合するため 'p' (parameter) を使用
        p = gen_spec.treesitter({ a = '@parameter.outer', i = '@parameter.inner' }),
        o = gen_spec.treesitter({
          a = { '@conditional.outer', '@loop.outer' },
          i = { '@conditional.inner', '@loop.inner' },
        }),
      },
      -- Neovim 0.12 のビルトイン `an`/`in` (treesitter 範囲拡大・縮小) と競合するため無効化
      mappings = {
        around_next = '',
        inside_next = '',
        around_last = '',
        inside_last = '',
      },
      -- 無効なテキストオブジェクトのエラーメッセージを抑制
      silent = true,
    })

    require('mini.sessions').setup({
      autoread = false,
      -- 終了時の保存は下の VimLeavePre で cwd 名のセッションに行う
      -- (mini の autowrite は v:this_session が設定済みのときしか書かない)
      directory = vim.fn.stdpath('data') .. '/sessions',
      -- cwd 直下のローカルセッション (Session.vim) は使わない
      file = '',
    })

    -- ファイル引数付きの起動 (git commit の EDITOR など) は単発の編集なので、cwd のセッションを上書きしない。
    -- 終了時の引数リストは :args で変わるため、起動時に判定する
    local file_args = vim.iter(vim.fn.argv(-1, -1)):any(function(arg)
      return vim.fn.isdirectory(arg) == 0
    end)
    vim.api.nvim_create_autocmd('VimLeavePre', {
      group = vim.api.nvim_create_augroup('auto_save_session', { clear = true }),
      callback = function()
        if file_args and vim.v.this_session == '' then
          return
        end
        local bufs = vim.fn.getbufinfo({ buflisted = 1 })
        if #bufs > 0 then
          require('mini.sessions').write(require('utils.session').name(), { force = true })
        end
      end,
    })
  end,
}

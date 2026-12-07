-- https://github.com/neovim/nvim-lspconfig

return {
  'neovim/nvim-lspconfig',
  init = function()
    local function format(diagnostic)
      if diagnostic.source then
        return string.format('[%s] %s', diagnostic.source, diagnostic.message)
      end
      return diagnostic.message
    end

    vim.diagnostic.config({
      virtual_text = { format = format },
      severity_sort = true,
      float = { format = format },
      signs = {
        text = {
          [vim.diagnostic.severity.ERROR] = '󰅚 ',
          [vim.diagnostic.severity.WARN] = '󰀪 ',
          [vim.diagnostic.severity.HINT] = '󰌶 ',
          [vim.diagnostic.severity.INFO] = ' ',
        },
      },
    })
  end,

  config = function()
    -- Set default capabilities for all LSP clients to use the same position encoding
    vim.lsp.config('*', {
      capabilities = require('blink.cmp').get_lsp_capabilities({
        general = {
          positionEncodings = { 'utf-16' },
        },
      }),
    })

    vim.lsp.inlay_hint.enable()
    vim.lsp.linked_editing_range.enable()

    local servers = {
      'astro',
      'bashls',
      'biome',
      'cssmodules_ls',
      'denols',
      'dockerls',
      'eslint',
      'html',
      'jsonls',
      'kakehashi',
      'lua_ls',
      'markdown_oxide',
      'nil_ls',
      'nixd',
      'postgres_lsp',
      'serve_d',
      'tailwindcss',
      'taplo',
      'vtsls',
      'vue_ls',
      'yamlls',
      'zls',
    }

    if vim.fn.executable(vim.env.RUBY_LSP_COMMAND or 'ruby-lsp') == 1 then
      table.insert(servers, 'ruby_lsp')
    end

    vim.lsp.enable(servers)
  end,
}

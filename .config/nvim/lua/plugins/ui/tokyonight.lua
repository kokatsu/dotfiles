-- https://github.com/folke/tokyonight.nvim

local palette = require('utils.palette')

return {
  'folke/tokyonight.nvim',
  priority = 1000,
  opts = {
    style = palette.style(),
    transparent = true,
    styles = {
      sidebars = 'transparent',
      floats = 'transparent',
    },
    on_colors = function(c)
      -- Nix (nix/home/tokyonight-palette.nix) が生成する、紫の置き換え表
      local recolor = require('utils.recolor')
      local function walk(t)
        for k, v in pairs(t) do
          if type(v) == 'table' then
            walk(v)
          elseif type(v) == 'string' then
            t[k] = recolor[v:lower()] or v
          end
        end
      end
      walk(c)
    end,
    on_highlights = function(hl, c)
      local util = require('tokyonight.util')
      -- 非アクティブな分割ウィンドウの背景 (autocmds.lua が winhighlight で割り当てる)
      hl.DimInactive = { fg = c.fg, bg = util.blend(c.bg_highlight, 0.6, c.bg) }
      hl.FloatBorder = { fg = c.dark3 }
      hl.Pmenu = { bg = c.bg_dark }
      hl.PmenuSel = { bg = c.bg_highlight }
      hl.WinSeparator = { fg = c.comment, bg = 'NONE' }
      hl.LineNr = { fg = c.comment, bg = 'NONE' }
      hl['@markup.raw.markdown_inline'] = { fg = c.fg_dark, bg = c.bg_highlight }
    end,
  },
  config = function(_, opts)
    require('tokyonight').setup(opts)
    vim.cmd.colorscheme('tokyonight')
  end,
}

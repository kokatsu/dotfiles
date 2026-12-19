-- https://blog.atusy.net/2025/04/15/nvim-filetype-matching-with-shebang/

vim.filetype.add({
  -- フルパスに対してマッチング
  pattern = {
    -- 拡張子がないので、任意のファイルパスにマッチさせる
    ['.*'] = {
      ---@param _ string ファイルパス
      ---@param bufnr number バッファ番号
      ---@return string | nil ファイルタイプ
      function(_, bufnr)
        if require('utils.shebang')(bufnr) == 'bun' then
          return 'typescript'
        end
      end,
      -- どうしてもファイルタイプを判定できなかった時に使うので、
      -- priorityを下げておく
      { priority = -math.huge },
    },
  },
})

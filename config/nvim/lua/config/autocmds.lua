-- スマートクリップボード: yank操作のみシステムクリップボードに同期
-- d/c/x等ではクリップボードを上書きしない
local last_yank
vim.api.nvim_create_autocmd('TextYankPost', {
  group = vim.api.nvim_create_augroup('yank_to_clipboard', { clear = true }),
  callback = function()
    vim.hl.hl_op({ timeout = 200 })
    local event = vim.v.event
    if event.operator == 'y' then
      vim.fn.setreg('+', event.regcontents, event.regtype)
      last_yank = event.regcontents
    end
  end,
})

vim.api.nvim_create_autocmd('FocusGained', {
  group = vim.api.nvim_create_augroup('clipboard_to_unnamed', { clear = true }),
  callback = function()
    local clip = vim.fn.getreginfo('+')
    local lines = clip.regcontents
    if not lines or #lines == 0 or (#lines == 1 and lines[1] == '' and clip.regtype ~= 'V') then
      return
    end
    if not vim.deep_equal(lines, last_yank) then
      vim.fn.setreg('"', lines, clip.regtype)
    end
  end,
})

vim.api.nvim_create_autocmd('BufReadPost', {
  group = vim.api.nvim_create_augroup('restore_cursor', { clear = true }),
  callback = function()
    -- Git はコミットメッセージなどを毎回同じ名前で書き直すため、前回の位置に意味がない
    if
      vim.tbl_contains({ 'gitcommit', 'gitrebase' }, vim.bo.filetype)
      or vim.fn.expand('%:t') == 'addp-hunk-edit.diff'
    then
      return
    end
    local mark = vim.api.nvim_buf_get_mark(0, '"')
    if mark[1] > 0 and mark[1] <= vim.api.nvim_buf_line_count(0) then
      vim.api.nvim_win_set_cursor(0, mark)
    end
  end,
})

-- snacks_dashboardでの:qをフリーズさせない
-- GIFアニメーション(chafa)が実行中のため、:qaで強制終了する
vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('dashboard_quit', { clear = true }),
  pattern = 'snacks_dashboard',
  callback = function()
    vim.keymap.set('ca', 'q', function()
      if vim.fn.getcmdtype() == ':' and vim.fn.getcmdline() == 'q' then
        return 'qa'
      end
      return 'q'
    end, { buffer = true, expr = true })
    vim.keymap.set('ca', 'q!', function()
      if vim.fn.getcmdtype() == ':' and vim.fn.getcmdline() == 'q!' then
        return 'qa!'
      end
      return 'q!'
    end, { buffer = true, expr = true })
  end,
})

-- 外部でファイルが変更された後、LSPに変更を通知して診断を更新
-- Claude Code等の外部ツールによる変更後にrust-analyzer等の診断を反映させる
local line_endings = { dos = '\r\n', mac = '\r' }
vim.api.nvim_create_autocmd('FileChangedShellPost', {
  group = vim.api.nvim_create_augroup('lsp_did_save_on_external_change', { clear = true }),
  pattern = '*',
  callback = function(event)
    local bufnr = event.buf
    local clients = vim.lsp.get_clients({ bufnr = bufnr })
    local text
    for _, client in ipairs(clients) do
      local sync = client.server_capabilities.textDocumentSync
      local save_opts = type(sync) == 'table' and sync.save or nil
      if save_opts then
        local params = { textDocument = vim.lsp.util.make_text_document_params(bufnr) }
        if type(save_opts) == 'table' and save_opts.includeText then
          if not text then
            local line_ending = line_endings[vim.bo[bufnr].fileformat] or '\n'
            text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), line_ending)
            if vim.bo[bufnr].endofline then
              text = text .. line_ending
            end
          end
          params.text = text
        end
        client:notify('textDocument/didSave', params, bufnr)
      end
    end
  end,
})

local group = vim.api.nvim_create_augroup('ime_off_on_insert_leave', {})
-- `!zenhan 0` は同期実行でWindowsプロセスの起動を待つため、ESCの度に
-- 実測212msブロックする。IMEを戻す動作は維持したまま非同期に投げる。
if vim.fn.has('wsl') == 1 then
  vim.api.nvim_create_autocmd('InsertLeave', {
    group = group,
    callback = function()
      if vim.fn.executable('zenhan') == 1 then
        vim.system({ 'zenhan', '0' }, { detach = true })
      end
    end,
  })
end

-- 置換のパターンが検索パターンとして残り、範囲外の一致までハイライトされるのを消す
vim.api.nvim_create_autocmd('CmdlineLeave', {
  group = vim.api.nvim_create_augroup('nohlsearch_after_substitute', { clear = true }),
  callback = function()
    if vim.fn.getcmdtype() ~= ':' or vim.v.event.abort then
      return
    end
    local ok, parsed = pcall(vim.api.nvim_parse_cmd, vim.fn.getcmdline(), {})
    if ok and parsed.cmd == 'substitute' then
      -- autocmd 内の :nohlsearch は抜けるときに元へ戻される (:help autocmd-searchpat)
      vim.schedule(function()
        vim.cmd.nohlsearch()
      end)
    end
  end,
})

-- フォーカスを失ったときにVisualモードを解除する
-- 別ペーンから戻ったときにVisualモードに気づかず操作するミスを防ぐ
vim.api.nvim_create_autocmd('FocusLost', {
  group = vim.api.nvim_create_augroup('visual_off_on_focus_lost', { clear = true }),
  callback = function()
    local mode = vim.api.nvim_get_mode().mode
    if mode == 'v' or mode == 'V' or mode == '\22' then
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'n', false)
    end
  end,
})

-- ターミナルバッファでは scrolloff を切って再描画を軽くする
vim.api.nvim_create_autocmd('TermOpen', {
  group = vim.api.nvim_create_augroup('terminal_light_ui', { clear = true }),
  callback = function()
    vim.wo.scrolloff = 0
    vim.wo.sidescrolloff = 0
  end,
})

-- 非アクティブな分割ウィンドウだけ背景を変える。グローバルの NormalNC に色を付けると、
-- NormalNC を差し替えないプラグインの float (noice の cmdline, blink のメニューなど) にも乗る。
-- 新しいウィンドウは開いた時点のウィンドウの winhighlight を受け継ぐため、カレントからは外しておく
local dim_inactive = 'NormalNC:DimInactive'
vim.api.nvim_create_autocmd({ 'VimEnter', 'WinEnter' }, {
  group = vim.api.nvim_create_augroup('dim_inactive_windows', { clear = true }),
  callback = function()
    local current = vim.api.nvim_get_current_win()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local winhl = vim.wo[win].winhighlight
      local parts = vim.tbl_filter(function(part)
        return part ~= dim_inactive
      end, vim.split(winhl, ',', { trimempty = true }))
      if win ~= current and vim.api.nvim_win_get_config(win).relative == '' then
        table.insert(parts, dim_inactive)
      end
      local want = table.concat(parts, ',')
      if want ~= winhl then
        vim.api.nvim_set_option_value('winhighlight', want, { win = win, scope = 'local' })
      end
    end
  end,
})

vim.api.nvim_create_autocmd('QuitPre', {
  group = vim.api.nvim_create_augroup('close_special_windows_on_quit', { clear = true }),
  callback = function()
    -- QuitPre は未保存の変更で終了が拒否される場合にも実行される。
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      local buftype = vim.bo[buf].buftype
      if vim.bo[buf].modified and (buftype == '' or buftype == 'acwrite') then
        return
      end
    end
    local current_win = vim.api.nvim_get_current_win()
    local targets = {}
    local current_tab = vim.api.nvim_get_current_tabpage()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if win ~= current_win and vim.api.nvim_win_get_config(win).relative == '' then
        local buftype = vim.bo[vim.api.nvim_win_get_buf(win)].buftype
        if buftype ~= 'quickfix' and buftype ~= 'help' then
          return
        end
        if vim.api.nvim_win_get_tabpage(win) == current_tab then
          targets[#targets + 1] = win
        end
      end
    end
    for _, win in ipairs(targets) do
      vim.api.nvim_win_close(win, false)
    end
  end,
  desc = 'Close help and quickfix windows on quit',
})

-- mini.trailspace は VeryLazy で読まれるため、起動直後の書き込み (nvim file +wq) にも効くようここで張る
vim.api.nvim_create_autocmd('BufWritePre', {
  group = vim.api.nvim_create_augroup('trim_trailing_whitespace', { clear = true }),
  callback = function()
    if
      vim.bo.buftype ~= ''
      or vim.tbl_contains({ 'diff', 'gitcommit', 'markdown' }, vim.bo.filetype)
      or vim.tbl_get(vim.b, 'editorconfig', 'trim_trailing_whitespace') == 'false'
    then
      return
    end
    local pos = vim.api.nvim_win_get_cursor(0)
    vim.cmd([[keeppatterns %s/\s\+$//e]])
    pcall(vim.api.nvim_win_set_cursor, 0, pos)
  end,
})

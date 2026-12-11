-- プラグインロードをログに記録し、未使用プラグインを通知
-- ログ: ~/.local/share/nvim/lazy-load.log
do
  local logfile = vim.fn.stdpath('data') .. '/lazy-load.log'
  local lockfile = logfile .. '.lock'
  local seconds_per_day = 86400
  local unused_days_threshold = 30
  local log_retention_days = 90
  local ffi = require('ffi')
  ffi.cdef('int flock(int fd, int operation);')
  local lock_exclusive = 2 -- LOCK_EX in <sys/file.h>

  local function with_log_lock(fn)
    -- ログ本体は rename で置き換わるため、同じファイルをロックし続けられる別パスを使う。
    local fd, err = vim.uv.fs_open(lockfile, 'a', 384) -- 0600
    if not fd then
      return false, err
    end
    if ffi.C.flock(fd, lock_exclusive) ~= 0 then
      local errno = ffi.errno()
      vim.uv.fs_close(fd)
      return false, ('flock failed (errno %d)'):format(errno)
    end
    local ok, result = pcall(fn)
    vim.uv.fs_close(fd)
    return ok, result
  end

  local append_error_reported = false
  vim.api.nvim_create_autocmd('User', {
    group = vim.api.nvim_create_augroup('lazy_load_log', { clear = true }),
    pattern = 'LazyLoad',
    callback = function(event)
      local ok, err = with_log_lock(function()
        local row = os.date('%Y-%m-%d') .. '\t' .. event.data
        assert(vim.fn.writefile({ row }, logfile, 'aS') == 0, 'Cannot append to ' .. logfile)
      end)
      if not ok and not append_error_reported then
        append_error_reported = true
        vim.notify('Log append failed: ' .. tostring(err), vim.log.levels.WARN)
      end
    end,
  })

  local function rotate_log()
    local f = io.open(logfile, 'r')
    if not f then
      return
    end

    local retention_threshold = os.date('%Y-%m-%d', os.time() - log_retention_days * seconds_per_day)
    local last_loaded = {}
    local retained = {}
    local total_lines = 0
    local oldest_date
    for line in f:lines() do
      local date, name = line:match('^(%d%d%d%d%-%d%d%-%d%d)\t(.+)$')
      if date and name then
        total_lines = total_lines + 1
        if not oldest_date or date < oldest_date then
          oldest_date = date
        end
        if not last_loaded[name] or date > last_loaded[name] then
          last_loaded[name] = date
        end
        if date >= retention_threshold then
          retained[#retained + 1] = line
        end
      end
    end
    f:close()

    local report = { last_loaded = last_loaded, oldest_date = oldest_date }
    if #retained ~= total_lines then
      local ok, err = pcall(function()
        local tmpfile = logfile .. '.tmp'
        assert(vim.fn.writefile(retained, tmpfile, 'S') == 0, 'Cannot write ' .. tmpfile)
        assert(os.rename(tmpfile, logfile))
      end)
      if not ok then
        report.rotation_error = err
      end
    end
    return report
  end

  vim.api.nvim_create_autocmd('User', {
    group = vim.api.nvim_create_augroup('unused_plugin_report', { clear = true }),
    pattern = 'VeryLazy',
    once = true,
    callback = function()
      local ok, report = with_log_lock(rotate_log)
      if not ok then
        vim.notify('Log rotation failed: ' .. tostring(report), vim.log.levels.WARN)
        return
      end
      if not report then
        return
      end
      if report.rotation_error then
        vim.notify('Log rotation failed: ' .. tostring(report.rotation_error), vim.log.levels.WARN)
      end

      local threshold_date = os.date('%Y-%m-%d', os.time() - unused_days_threshold * seconds_per_day)
      if not report.oldest_date or report.oldest_date > threshold_date then
        return
      end

      local plugins = require('lazy').plugins()
      local unused = {}
      for _, plugin in ipairs(plugins) do
        local name = plugin.name
        -- lazy.nvim 本体・依存ライブラリ・startプラグインは除外
        -- startプラグイン(lazy=false)はLazyLoadイベントを発火しないためログに残らない
        -- plugin._.dep は lazy.nvim の内部 API。更新で消えると依存ライブラリまで
        -- 未使用扱いになる
        if name ~= 'lazy.nvim' and not (plugin._ and plugin._.dep) and plugin.lazy then
          local last = report.last_loaded[name]
          if not last then
            -- 新規追加プラグインには猶予期間を設ける
            -- プラグインディレクトリの変更日時をインストール日の代替とする
            local dir_mtime = plugin.dir and vim.fn.getftime(plugin.dir)
            if
              not dir_mtime
              or dir_mtime <= 0
              or (os.time() - dir_mtime) >= unused_days_threshold * seconds_per_day
            then
              table.insert(unused, name .. ' (ログに記録なし)')
            end
          elseif last < threshold_date then
            table.insert(unused, name .. ' (最終: ' .. last .. ')')
          end
        end
      end

      if #unused > 0 then
        table.sort(unused)
        vim.notify(
          unused_days_threshold
            .. '日以上ロードされていないプラグイン:\n'
            .. table.concat(unused, '\n'),
          vim.log.levels.WARN,
          { title = 'Unused Plugins' }
        )
      end
    end,
  })
end

-- スマートクリップボード: yank操作のみシステムクリップボードに同期
-- d/c/x等ではクリップボードを上書きしない
local last_yank
vim.api.nvim_create_autocmd('TextYankPost', {
  group = vim.api.nvim_create_augroup('yank_to_clipboard', { clear = true }),
  callback = function()
    vim.hl.on_yank({ timeout = 200 })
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

-- https://minerva.mamansoft.net/Notes/%E3%83%95%E3%82%A1%E3%82%A4%E3%83%AB%E3%81%8C%E5%A4%89%E6%9B%B4%E3%81%95%E3%82%8C%E3%81%9F%E3%82%89%E8%87%AA%E5%8B%95%E3%81%A7%E5%86%8D%E8%AA%AD%E3%81%BF%E8%BE%BC%E3%81%BF+(Neovim)
-- 外部からファイルを変更されたら反映する
-- CursorHold/CursorHoldIを追加してClaude Code等の外部ツールによる変更を検知
-- コマンドラインウィンドウ (q:) 内の checktime は E11 になる
vim.api.nvim_create_autocmd({ 'WinEnter', 'FocusGained', 'BufEnter', 'CursorHold', 'CursorHoldI' }, {
  group = vim.api.nvim_create_augroup('checktime', { clear = true }),
  pattern = '*',
  callback = function()
    if vim.fn.getcmdwintype() == '' then
      vim.cmd.checktime()
    end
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
    if vim.bo.buftype ~= '' or vim.tbl_contains({ 'diff', 'gitcommit', 'markdown' }, vim.bo.filetype) then
      return
    end
    local pos = vim.api.nvim_win_get_cursor(0)
    vim.cmd([[keeppatterns %s/\s\+$//e]])
    pcall(vim.api.nvim_win_set_cursor, 0, pos)
  end,
})

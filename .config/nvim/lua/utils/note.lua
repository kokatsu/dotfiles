-- bin/memo / bin/daily 連携ユーティリティ

local M = {}

--- `<name> --no-edit <args>` を実行し、stdout に 1 行で出力されたパスを開く
--- (コマンド自身に $EDITOR を起動させると Neovim の中で Neovim が開いてしまう)。
--- 作成先は Neovim の cwd から見た Git リポジトリルート配下。
---@param name 'memo'|'daily'
---@param args? string[]
function M.open(name, args)
  local cmd = vim.list_extend({ name, '--no-edit' }, args or {})
  local result = vim.system(cmd, { text = true }):wait()
  if result.code ~= 0 then
    local message = vim.trim(result.stderr or '')
    if message == '' then
      message = ('%s が終了コード %d で失敗しました'):format(name, result.code)
    end
    vim.notify(message, vim.log.levels.ERROR)
    return
  end

  local path = vim.trim(result.stdout or '')
  if path == '' then
    vim.notify(('%s がパスを出力しませんでした'):format(name), vim.log.levels.ERROR)
    return
  end

  vim.cmd.edit(vim.fn.fnameescape(path))
end

return M

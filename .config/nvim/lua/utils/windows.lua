-- WSL から Windows 側を操作するユーティリティ

local M = {}

--- URL を Windows 側の既定ブラウザで開く。
--- gsub は置換回数も返すため括弧で 1 値に絞る (cmd.exe に余分な引数を渡さない)
---@param url string
function M.open_url(url)
  vim.fn.jobstart({ 'cmd.exe', '/c', 'start', (url:gsub('&', '^&')) }, { detach = true })
end

function M.xsel_clipboard()
  local last_copy
  local reported_error = false

  local function run_xsel(flag, input)
    local lines = vim.fn.systemlist({ 'xsel', flag }, input, 1)
    if vim.v.shell_error == 0 then
      return lines
    end
    if not reported_error then
      reported_error = true
      vim.api.nvim_echo(
        { { 'clipboard: xsel: ' .. (lines[1] or tostring(vim.v.shell_error)), 'WarningMsg' } },
        true,
        {}
      )
    end
  end

  local function copy(lines, regtype)
    local result = run_xsel('-ib', lines)
    last_copy = result and { lines, regtype } or nil
  end

  local function paste()
    local lines = run_xsel('-ob', '')
    -- xsel はプレーンテキストのみを運ぶため、コピーしたテキストと一致する間だけ型を使う。
    if last_copy and vim.deep_equal(lines, last_copy[1]) then
      return last_copy
    end
    last_copy = nil
    return lines or 0
  end

  return {
    name = 'xsel-wslg',
    copy = { ['+'] = copy, ['*'] = copy },
    paste = { ['+'] = paste, ['*'] = paste },
  }
end

return M

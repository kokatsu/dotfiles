return function(bufnr)
  local line = vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1] or ''
  local executable, args = line:match('^#!%s*(%S+)%s*(.*)$')
  if executable == '/usr/bin/env' then
    executable = args:gsub('^%-S%s+', ''):match('^(%S+)')
  end
  return executable and vim.fs.basename(executable)
end

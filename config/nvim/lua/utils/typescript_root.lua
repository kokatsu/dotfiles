-- 同じ階層の package.json は Deno プロジェクトでも使うため deno.json を優先する。
local markers = { 'deno.json', 'deno.jsonc', 'package.json', 'tsconfig.json', 'jsconfig.json' }

return function(runtime)
  return function(bufnr, on_dir)
    local dir = vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr))
    if vim.b[bufnr].is_deno then
      if runtime == 'deno' then
        on_dir(dir)
      end
      return
    end

    local marker = vim.fs.find(markers, { path = dir, upward = true, type = 'file', follow = true })[1]
    if marker then
      local project_runtime = vim.fs.basename(marker):match('^deno%.') and 'deno' or 'node'
      if project_runtime == runtime then
        on_dir(vim.fs.dirname(marker))
      end
    end
  end
end

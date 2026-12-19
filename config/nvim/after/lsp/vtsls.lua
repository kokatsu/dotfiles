local function vue_language_server_path()
  local bin = vim.fn.exepath('vue-language-server')
  if bin == '' then
    return nil
  end
  local prefix = vim.fn.resolve(bin):match('(/nix/store/[^/]+)')
  return prefix and vim.fn.glob(prefix .. '/lib/*/packages/language-server', false, true)[1]
end

---@type vim.lsp.Config
return {
  filetypes = { 'javascript', 'javascriptreact', 'typescript', 'typescriptreact', 'vue', 'svelte' },
  workspace_required = true,
  root_dir = require('utils.typescript_root')('node'),
  settings = {
    vtsls = {
      tsserver = {
        globalPlugins = {
          {
            name = '@vue/typescript-plugin',
            location = vue_language_server_path(),
            languages = { 'vue' },
            configNamespace = 'typescript',
          },
        },
      },
    },
  },
}

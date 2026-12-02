-- Smoke tests for custom Neovim plugin/ files and lua/utils modules
-- Run: nvim --headless --clean -l tests/test-nvim-config.lua

local errors = {}
local pass_count = 0

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    pass_count = pass_count + 1
    print('  PASS ' .. name)
  else
    table.insert(errors, name .. ': ' .. tostring(err))
    print('  FAIL ' .. name .. ': ' .. tostring(err))
  end
end

local function assert_true(cond, msg)
  if not cond then
    error(msg or 'assertion failed')
  end
end

-- Test clipboard provider: verifies + / * registers without any OS clipboard tool
local clipboard_store = { ['+'] = { { '' }, 'v' }, ['*'] = { { '' }, 'v' } }
vim.g.clipboard = {
  name = 'test',
  copy = {
    ['+'] = function(lines, regtype)
      clipboard_store['+'] = { lines, regtype }
    end,
    ['*'] = function(lines, regtype)
      clipboard_store['*'] = { lines, regtype }
    end,
  },
  paste = {
    ['+'] = function()
      return clipboard_store['+'][1], clipboard_store['+'][2]
    end,
    ['*'] = function()
      return clipboard_store['*'][1], clipboard_store['*'][2]
    end,
  },
}

local plugin_dir = vim.fn.getcwd() .. '/.config/nvim/plugin'
if vim.fn.isdirectory(plugin_dir) == 0 then
  -- selene: allow(incorrect_standard_library_use)
  io.stderr:write('ERROR: Run from the dotfiles repository root\n')
  os.exit(1)
end

local plugin_files = vim.fn.glob(plugin_dir .. '/*.lua', false, true)
vim.opt.rtp:prepend(vim.fn.getcwd() .. '/.config/nvim')

print('=== Neovim Config Smoke Tests ===')
print('')

local palette = require('utils.palette')

local function with_catppuccin_env(flavor, accent, light_flavor, fn)
  local previous = {
    flavor = vim.env.CATPPUCCIN_FLAVOR,
    accent = vim.env.CATPPUCCIN_ACCENT,
    light_flavor = vim.env.CATPPUCCIN_NVIM_LIGHT_FLAVOR,
  }
  vim.env.CATPPUCCIN_FLAVOR = flavor
  vim.env.CATPPUCCIN_ACCENT = accent
  vim.env.CATPPUCCIN_NVIM_LIGHT_FLAVOR = light_flavor
  local ok, err = pcall(fn)
  vim.env.CATPPUCCIN_FLAVOR = previous.flavor
  vim.env.CATPPUCCIN_ACCENT = previous.accent
  vim.env.CATPPUCCIN_NVIM_LIGHT_FLAVOR = previous.light_flavor
  if not ok then
    error(err)
  end
end

test('Catppuccin environment defaults when values are unset', function()
  with_catppuccin_env(nil, nil, nil, function()
    assert_true(palette.flavor() == 'mocha', 'unexpected default flavor')
    assert_true(palette.accent() == 'blue', 'unexpected default accent')
    assert_true(palette.light_flavor() == 'latte', 'unexpected default light flavor')
  end)
end)

test('Catppuccin environment rejects empty values', function()
  with_catppuccin_env('', '', '', function()
    assert_true(palette.flavor() == 'mocha', 'empty flavor did not use the default')
    assert_true(palette.accent() == 'blue', 'empty accent did not use the default')
    assert_true(palette.light_flavor() == 'latte', 'empty light flavor did not use the default')
  end)
end)

test('Catppuccin accent follows the palette without mutating it', function()
  local original = package.loaded['catppuccin.palettes']
  local source = { blue = '#blue', mauve = '#mauve' }
  package.loaded['catppuccin.palettes'] = {
    get_palette = function()
      return source
    end,
  }
  local ok, err = pcall(function()
    with_catppuccin_env('frappe', 'mauve', 'latte', function()
      local resolved = palette.get()
      assert_true(palette.flavor() == 'frappe', 'custom flavor was not preserved')
      assert_true(resolved.accent == '#mauve', 'custom accent was not resolved')
      assert_true(source.accent == nil, 'source palette was mutated')
    end)
  end)
  package.loaded['catppuccin.palettes'] = original
  if not ok then
    error(err)
  end
end)

print('')

for _, file in ipairs(plugin_files) do
  local name = vim.fn.fnamemodify(file, ':t')
  test('plugin/' .. name .. ' loads without error', function()
    vim.cmd.source(file)
  end)
end

print('')

-- lazy.lua lists every spec explicitly, so an unlisted file is silently never loaded
local config_dir = vim.fn.getcwd() .. '/.config/nvim'
local lazy_source = table.concat(
  vim.tbl_map(function(line)
    return (line:gsub('%-%-.*$', ''))
  end, vim.fn.readfile(config_dir .. '/lua/config/lazy.lua')),
  '\n'
)
local required_specs = {}
for _, module in lazy_source:gmatch([[%f[%w_]require%s*%(?%s*(['"])(plugins%.[%w_.%-]+)%1]]) do
  required_specs[module] = true
end

local function check_specs(dir, prefix)
  for name, kind in vim.fs.dir(dir) do
    local path = dir .. '/' .. name
    local module = name == 'init.lua' and prefix or prefix .. '.' .. name:gsub('%.lua$', '')
    -- Snacks splits one spec across several private modules.
    local snacks_spec = module == 'plugins.snacks' and vim.fn.filereadable(path .. '/init.lua') == 1
    if kind == 'directory' and not snacks_spec then
      check_specs(path, module)
    elseif kind == 'directory' or name:match('%.lua$') then
      test('lazy.lua requires ' .. module, function()
        assert_true(required_specs[module], 'spec not listed')
      end)
    end
  end
end
check_specs(config_dir .. '/lua/plugins', 'plugins')

print('')

-- move.lua keymaps
for _, m in ipairs({
  { 'n', '<M-j>' },
  { 'n', '<M-k>' },
  { 'n', '<M-h>' },
  { 'n', '<M-l>' },
  { 'x', '<M-j>' },
  { 'x', '<M-k>' },
  { 'x', '<M-h>' },
  { 'x', '<M-l>' },
}) do
  test(string.format('keymap %s (%s) exists', m[2], m[1]), function()
    assert_true(vim.fn.maparg(m[2], m[1]) ~= '', 'keymap not found')
  end)
end

print('')

-- trailspace.lua
test('Trailspace highlight is visible after startup', function()
  local hl = vim.api.nvim_get_hl(0, { name = 'Trailspace' })
  assert_true(hl.bg ~= nil, 'Trailspace highlight has no background right after loading')
end)

test('Trailspace match is added in normal buffers', function()
  vim.cmd('doautocmd BufWinEnter')
  -- matchadd is deferred via vim.schedule; flush the event loop
  vim.wait(10, function()
    return false
  end)
  local found = false
  for _, match in ipairs(vim.fn.getmatches()) do
    if match.group == 'Trailspace' then
      found = true
      break
    end
  end
  assert_true(found, 'Trailspace match not found in window')
end)

test('trailspace trims trailing whitespace on BufWritePre', function()
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(buf)
  vim.bo.buftype = ''
  vim.bo.filetype = 'lua'
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'hello   ', 'world  ', 'clean' })
  vim.api.nvim_exec_autocmds('BufWritePre', { group = 'trailspace', buffer = buf })
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  assert_true(lines[1] == 'hello', 'line 1: expected "hello", got "' .. lines[1] .. '"')
  assert_true(lines[2] == 'world', 'line 2: expected "world", got "' .. lines[2] .. '"')
  assert_true(lines[3] == 'clean', 'line 3: expected "clean", got "' .. lines[3] .. '"')
  vim.api.nvim_buf_delete(buf, { force = true })
end)

test('trailing whitespace is NOT trimmed for markdown', function()
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(buf)
  vim.bo.buftype = ''
  vim.bo.filetype = 'markdown'
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'hello   ', 'world  ' })
  vim.api.nvim_exec_autocmds('BufWritePre', { group = 'trailspace', buffer = buf })
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  assert_true(lines[1] == 'hello   ', 'line 1: trailing spaces were removed')
  assert_true(lines[2] == 'world  ', 'line 2: trailing spaces were removed')
  vim.api.nvim_buf_delete(buf, { force = true })
end)

print('')

-- SQL helpers
local codeblock = dofile(vim.fn.getcwd() .. '/.config/nvim/lua/utils/codeblock.lua')
package.loaded['utils.codeblock'] = codeblock
local sql = dofile(vim.fn.getcwd() .. '/.config/nvim/lua/utils/sql.lua')

local function with_buffer(filetype, lines, cursor_line, fn)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(buf)
  vim.bo.filetype = filetype
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_win_set_cursor(0, { cursor_line, 0 })
  fn()
  vim.api.nvim_buf_delete(buf, { force = true })
end

test('SQL helper finds enclosing Markdown fenced block', function()
  with_buffer('markdown', { 'text', '```sql', 'SELECT *', 'FROM users;', '```', 'text' }, 4, function()
    local line1, line2 = sql.current_query_range()
    assert_true(line1 == 3, 'expected block to start at line 3')
    assert_true(line2 == 4, 'expected block to end at line 4')
  end)
end)

test('SQL helper finds current paragraph in SQL buffer', function()
  with_buffer('sql', { 'SELECT 1;', '', 'SELECT *', 'FROM users;', '', 'SELECT 2;' }, 4, function()
    local line1, line2 = sql.current_query_range()
    assert_true(line1 == 3, 'expected paragraph to start at line 3')
    assert_true(line2 == 4, 'expected paragraph to end at line 4')
  end)
end)

test('SQL helper ignores unmatched fences outside Markdown', function()
  with_buffer('sql', { '```sql', 'example', '', 'SELECT 1;' }, 4, function()
    local line1, line2 = sql.current_query_range()
    assert_true(line1 == 4 and line2 == 4, 'expected SQL paragraph fallback')
  end)
end)

test('SQL helper removes a terminator before an inline comment', function()
  with_buffer('sql', { 'SELECT 1; -- note' }, 1, function()
    sql.to_copy_stdout_csv(1, 1)
    assert_true(
      vim.fn.getreg('+') == "COPY (\nSELECT 1 -- note\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'unexpected COPY output'
    )
  end)
end)

test('SQL helper removes a terminator before later comment lines', function()
  with_buffer('sql', { 'SELECT 1;', '-- trailing note' }, 1, function()
    sql.to_copy_stdout_csv(1, 2)
    assert_true(
      vim.fn.getreg('+') == "COPY (\nSELECT 1\n-- trailing note\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'unexpected COPY output'
    )
  end)
end)

test('SQL helper trims whitespace around the removed terminator', function()
  with_buffer('sql', { '', '', 'SELECT 1 ;   ' }, 1, function()
    sql.to_copy_stdout_csv(1, 3)
    assert_true(
      vim.fn.getreg('+') == "COPY (\nSELECT 1\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'unexpected whitespace in COPY output'
    )
  end)
end)

test('SQL helper keeps semicolons inside PostgreSQL lexical constructs', function()
  for _, query in ipairs({
    [[SELECT 'one'';two';]],
    [[SELECT E'one\';two';]],
    [[SELECT $tag$body;still$tag$;]],
    [[SELECT $日本語$本文;続き$日本語$;]],
    [[SELECT /* outer ; /* inner ; */ still ; */ 1;]],
    [[SELECT "one"";two";]],
    [[SELECT $1;]],
  }) do
    with_buffer('sql', { query }, 1, function()
      sql.to_copy_stdout_csv(1, 1)
      local expected_body = query:sub(1, -2)
      assert_true(
        vim.fn.getreg('+') == 'COPY (\n' .. expected_body .. "\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
        'unexpected COPY output for ' .. query
      )
    end)
  end
end)

test('SQL helper copies a blank-line-formatted CTE as one statement', function()
  local query = {
    'WITH a AS (',
    '  SELECT 1',
    '',
    '), b AS (',
    '  SELECT 2',
    ')',
    'SELECT * FROM a JOIN b ON true;',
  }
  with_buffer('sql', query, 2, function()
    sql.current_query_to_copy_stdout_csv()
    local expected_body = table.concat(query, '\n'):sub(1, -2)
    assert_true(
      vim.fn.getreg('+') == 'COPY (\n' .. expected_body .. "\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'unexpected CTE output'
    )
  end)
end)

test('SQL helper selects one statement when multiple statements share a line', function()
  with_buffer('sql', { 'SELECT 1; SELECT 2;' }, 1, function()
    vim.api.nvim_win_set_cursor(0, { 1, 15 })
    sql.current_query_to_copy_stdout_csv()
    assert_true(
      vim.fn.getreg('+') == "COPY (\nSELECT 2\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'unexpected statement output'
    )
  end)
end)

test('SQL helper keeps the preceding statement selected on its inline comment', function()
  with_buffer('sql', { 'SELECT 1; -- first', 'SELECT 2;' }, 1, function()
    vim.api.nvim_win_set_cursor(0, { 1, 14 })
    sql.current_query_to_copy_stdout_csv()
    assert_true(
      vim.fn.getreg('+') == "COPY (\nSELECT 1 -- first\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'unexpected statement output'
    )
  end)
end)

test('SQL helper does not attach a previous inline comment to the next statement', function()
  with_buffer('sql', { 'SELECT 1; -- first', 'SELECT 2;' }, 2, function()
    sql.current_query_to_copy_stdout_csv()
    assert_true(
      vim.fn.getreg('+') == "COPY (\nSELECT 2\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'previous inline comment leaked into the next statement'
    )
  end)
end)

test('SQL helper treats psql meta-command lines as statement boundaries', function()
  with_buffer('sql', { 'SELECT 0;', '\\timing', 'SELECT 1;' }, 3, function()
    sql.current_query_to_copy_stdout_csv()
    assert_true(
      vim.fn.getreg('+') == "COPY (\nSELECT 1\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'psql meta-command blocked a later statement'
    )
  end)
end)

test('SQL helper preserves clipboard for unsafe explicit ranges', function()
  for _, lines in ipairs({
    { 'SELECT 1;', 'SELECT 2;' },
    { 'SELECT 1; SELECT 2' },
    { "SELECT 'unterminated;" },
    { 'SELECT $tag$unterminated;' },
    { 'SELECT /* unterminated;' },
    { 'SELECT 1$$unterminated;' },
    { '; -- no query' },
    { '\\set value 1', 'SELECT 1' },
    { 'SELECT 1 \\g' },
    { 'COPY (', 'SELECT 1', ") TO STDOUT WITH CSV HEADER \\g 'result.csv'" },
  }) do
    with_buffer('sql', lines, 1, function()
      vim.fn.setreg('+', 'sentinel')
      sql.to_copy_stdout_csv(1, #lines)
      assert_true(vim.fn.getreg('+') == 'sentinel', 'clipboard changed for unsafe input')
    end)
  end
end)

test('SQL helper keeps dollar signs in unquoted identifiers', function()
  with_buffer('sql', { 'SELECT col1$$value;' }, 1, function()
    sql.to_copy_stdout_csv(1, 1)
    assert_true(
      vim.fn.getreg('+') == "COPY (\nSELECT col1$$value\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'identifier dollar signs were treated as a dollar quote'
    )
  end)
end)

test('SQL helper requires a terminator for normal-mode SQL range detection', function()
  with_buffer('sql', { 'SELECT 1' }, 1, function()
    vim.fn.setreg('+', 'sentinel')
    sql.current_query_to_copy_stdout_csv()
    assert_true(vim.fn.getreg('+') == 'sentinel', 'clipboard changed for an ambiguous SQL range')
  end)
end)

test('SQL helper preserves clipboard after the final statement and in an empty SQL buffer', function()
  for _, lines in ipairs({ { 'SELECT 1;', '' }, { '' } }) do
    with_buffer('sql', lines, #lines, function()
      vim.fn.setreg('+', 'sentinel')
      sql.current_query_to_copy_stdout_csv()
      assert_true(vim.fn.getreg('+') == 'sentinel', 'clipboard changed outside a complete SQL statement')
    end)
  end
end)

test('SQL helper keeps the psql copy mapping behavior unchanged', function()
  with_buffer('sql', { 'SELECT 1;' }, 1, function()
    sql.current_query_to_copy_csv()
    assert_true(vim.fn.getreg('+') == "\\copy (SELECT 1) TO 'result.csv' WITH CSV HEADER", 'unexpected \\copy output')
  end)
end)

test('SQL helper converts the current Markdown fenced block', function()
  with_buffer('markdown', { '```sql', 'SELECT 1;', '```' }, 2, function()
    sql.current_query_to_copy_stdout_csv()
    assert_true(
      vim.fn.getreg('+') == "COPY (\nSELECT 1\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'unexpected Markdown fenced-block output'
    )
  end)
end)

test('SQL helper retains paragraph fallback outside SQL and Markdown', function()
  with_buffer('python', { 'SELECT 1;', '', 'ignored' }, 1, function()
    sql.current_query_to_copy_stdout_csv()
    assert_true(
      vim.fn.getreg('+') == "COPY (\nSELECT 1\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'unexpected non-SQL fallback output'
    )
  end)
end)

test('SQL helper rejects Markdown prose', function()
  with_buffer('markdown', { 'text', '', 'more text' }, 1, function()
    local line1, line2 = sql.current_query_range()
    assert_true(line1 == nil and line2 == nil, 'expected no query range')
  end)
end)

test('code block helper yanks contents without fences or language restriction', function()
  with_buffer('markdown', { '~~~lua', 'local value = 1', 'print(value)', '~~~' }, 2, function()
    codeblock.yank_current()
    assert_true(vim.fn.getreg('+') == 'local value = 1\nprint(value)', 'unexpected clipboard contents')
  end)
end)

test('code block helper rejects backticks in backtick fence info string', function()
  with_buffer('markdown', { '```foo``` bar', 'not a block' }, 2, function()
    local line1, line2, error_kind = codeblock.current_range()
    assert_true(line1 == nil and line2 == nil, 'expected no code block range')
    assert_true(error_kind == 'not_found', 'expected not_found')
  end)
end)

test('code block helper includes the closing fence line as a cursor position', function()
  with_buffer('markdown', { '```json', '{', '}', '```' }, 4, function()
    local line1, line2 = codeblock.current_range()
    assert_true(line1 == 2 and line2 == 3, 'expected contents inside closing fence')
  end)
end)

require('config.keymaps.editor')
local save_on_escape = vim.fn.maparg('<Esc>', 'i', false, true).callback

local function with_save_buffer(fn)
  local previous_buf = vim.api.nvim_get_current_buf()
  local previous_notify = vim.notify
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(buf)
  vim.bo[buf].swapfile = false
  vim.bo[buf].undofile = false
  local state = { writes = 0, messages = {}, dir = dir }
  local autocmd = vim.api.nvim_create_autocmd('BufWritePost', {
    buffer = buf,
    callback = function()
      state.writes = state.writes + 1
    end,
  })
  vim.notify = function(message, level)
    table.insert(state.messages, { message = message, level = level })
  end
  local ok, err = pcall(fn, state)
  vim.notify = previous_notify
  vim.api.nvim_del_autocmd(autocmd)
  vim.api.nvim_set_current_buf(previous_buf)
  vim.api.nvim_buf_delete(buf, { force = true })
  vim.fn.delete(dir, 'rf')
  if not ok then
    error(err)
  end
end

test('ESC saves only modified named buffers', function()
  with_save_buffer(function(state)
    local path = state.dir .. '/new.txt'
    vim.api.nvim_buf_set_name(0, path)
    save_on_escape()
    assert_true(state.writes == 0 and vim.fn.filereadable(path) == 0, 'unchanged new file was created')
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'content' })
    save_on_escape()
    assert_true(state.writes == 1 and not vim.bo.modified, 'modified file was not saved')
    assert_true(vim.fn.readfile(path)[1] == 'content', 'saved content differs')
    save_on_escape()
    assert_true(state.writes == 1, 'unchanged file was written again')
    assert_true(#state.messages == 0, 'successful save produced an error')
  end)
end)

test('ESC keeps unnamed edits without saving or notifying', function()
  with_save_buffer(function(state)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'scratch content' })
    save_on_escape()
    assert_true(state.writes == 0 and #state.messages == 0, 'unnamed buffer was saved or notified')
    assert_true(vim.bo.modified and vim.api.nvim_get_current_line() == 'scratch content', 'scratch edits were lost')
  end)
end)

test('ESC reports failed writes and preserves edits', function()
  with_save_buffer(function(state)
    vim.api.nvim_buf_set_name(0, state.dir .. '/missing/failed.txt')
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'unsaved content' })
    save_on_escape()
    assert_true(state.writes == 0 and vim.bo.modified, 'failed save cleared modified state')
    assert_true(vim.api.nvim_get_current_line() == 'unsaved content', 'failed save lost content')
    assert_true(#state.messages == 1 and state.messages[1].level == vim.log.levels.ERROR, 'save failure was hidden')
  end)
end)

test('ESC skips readonly, unmodifiable and special buffers', function()
  with_save_buffer(function(state)
    vim.api.nvim_buf_set_name(0, state.dir .. '/skip.txt')
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'keep content' })
    vim.bo.readonly = true
    save_on_escape()
    vim.bo.readonly = false
    vim.bo.modifiable = false
    save_on_escape()
    assert_true(vim.bo.modified, 'protected buffer lost modified state')
    vim.bo.modifiable = true
    vim.bo.buftype = 'nofile'
    save_on_escape()
    assert_true(state.writes == 0 and #state.messages == 0, 'protected buffer was saved or notified')
    assert_true(vim.api.nvim_get_current_line() == 'keep content', 'protected buffer lost content')
  end)
end)

test('kakehashi keeps Tree-sitter as the Markdown highlighter', function()
  local kakehashi = dofile(vim.fn.getcwd() .. '/.config/nvim/after/lsp/kakehashi.lua')
  with_buffer('markdown', { '# Heading', '', '- `code`' }, 1, function()
    local buf = vim.api.nvim_get_current_buf()
    vim.treesitter.start(buf)
    local client = { server_capabilities = { semanticTokensProvider = { full = true } } }
    kakehashi.on_attach(client, buf)
    vim.api.nvim_exec_autocmds('LspTokenUpdate', { buffer = buf, data = { client_id = 0, token = {} } })
    assert_true(vim.treesitter.highlighter.active[buf] ~= nil, 'Tree-sitter highlighting stopped')
    assert_true(client.server_capabilities.semanticTokensProvider == nil, 'kakehashi semantic tokens still enabled')
  end)
end)

test('Deno and Node select only the nearest workspace', function()
  local dir = vim.fn.tempname()
  local deno = dofile(config_dir .. '/after/lsp/denols.lua').root_dir
  local node = dofile(config_dir .. '/lua/plugins/lang/typescript-tools.lua').opts().root_dir
  local function check(name, markers, expected_deno, expected_node, shebang)
    local root = dir .. '/' .. name
    vim.fn.mkdir(root .. '/child/src', 'p')
    local real_root = assert(vim.uv.fs_realpath(root))
    for _, marker in ipairs(markers) do
      vim.fn.writefile({ '{}' }, root .. '/' .. marker)
    end
    local buf = vim.fn.bufadd(root .. '/child/src/main.ts')
    vim.b[buf].is_deno = shebang
    for _, server in ipairs({ { deno, expected_deno }, { node, expected_node } }) do
      local selected
      server[1](buf, function(path)
        selected = path
      end)
      assert(selected == (server[2] and real_root .. server[2]), name .. ': unexpected root ' .. tostring(selected))
    end
    vim.api.nvim_buf_delete(buf, { force = true })
  end
  check('deno', { 'deno.jsonc' }, '', nil)
  check('node', { 'jsconfig.json' }, nil, '')
  check('deno-child', { 'package.json', 'child/deno.json' }, '/child', nil)
  check('node-child', { 'deno.json', 'child/tsconfig.json' }, nil, '/child')
  check('combined', { 'package.json', 'deno.json' }, '', nil)
  check('shebang', { 'package.json' }, '/child/src', nil, true)
  check('standalone', {}, nil, nil)
  vim.fn.delete(dir, 'rf')
end)

test('shebang detection matches the executable including env -S', function()
  dofile(config_dir .. '/ftdetect/bun.lua')
  dofile(config_dir .. '/ftdetect/deno.lua')
  for _, case in ipairs({
    { 'bun run', 'typescript' },
    { '-S bun run', 'typescript' },
    { '-S bundle exec ruby', nil },
    { 'bundle', nil },
    { '-S deno run', 'typescript', true },
    { '-S denoise', nil },
  }) do
    local buf = vim.api.nvim_create_buf(false, false)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '#!/usr/bin/env ' .. case[1] })
    vim.api.nvim_exec_autocmds('BufReadPost', { buffer = buf, group = 'deno_shebang_filetype' })
    local ft = vim.bo[buf].filetype
    if ft == '' then
      ft = vim.filetype.match({ buf = buf, filename = 'script' })
    end
    assert((ft == 'typescript') == (case[2] == 'typescript'), case[1])
    assert(vim.b[buf].is_deno == case[3], case[1])
    vim.api.nvim_buf_delete(buf, { force = true })
  end
end)

test('dashboard restores the current cwd session and ignores legacy names', function()
  local dir, cwd = vim.fn.tempname(), vim.fn.getcwd()
  local a, b = dir .. '/a_b/c', dir .. '/a/b_c'
  vim.fn.mkdir(a, 'p')
  vim.fn.mkdir(b, 'p')
  local prev_plugin = package.loaded['mini.sessions']
  local ok, err = pcall(function()
    local session_name = require('utils.session').name
    local restore = vim.iter(require('plugins.snacks.dashboard').opts.preset.keys):find(function(key)
      return key.key == 's'
    end).action
    vim.api.nvim_set_current_dir(a)
    local name_a = session_name()
    local old = a:gsub('/', '_'):gsub('^_', '')
    local detected = { [old] = true }
    local read
    package.loaded['mini.sessions'] = {
      detected = detected,
      read = function(name)
        read = name
      end,
    }
    restore()
    assert(read == nil, 'restored the legacy session automatically')
    vim.api.nvim_set_current_dir(b)
    local name_b = session_name()
    assert(name_b ~= name_a, 'cwd session names collide')
    detected[name_a], detected[name_b] = true, true
    restore()
    assert(read == name_b, 'wrong session selected for ' .. b)
    vim.api.nvim_set_current_dir(a)
    restore()
    assert(read == name_a, 'wrong session selected for ' .. a)
  end)
  vim.api.nvim_set_current_dir(cwd)
  package.loaded['mini.sessions'] = prev_plugin
  vim.fn.delete(dir, 'rf')
  assert(ok, err)
end)

test('VeryLazy prunes old rows and reports never-loaded plugins after the observation period', function()
  local previous_data, previous_lazy, previous_notify = vim.env.XDG_DATA_HOME, package.loaded.lazy, vim.notify
  local dir = vim.fn.tempname()
  local ok, err = pcall(function()
    vim.env.XDG_DATA_HOME = dir
    local data = vim.fn.stdpath('data')
    vim.fn.mkdir(data, 'p')
    local log = data .. '/lazy-load.log'
    local past = os.date('%Y-%m-%d', os.time() - 120 * 86400)
    local recent = os.date('%Y-%m-%d') .. '\tseen'
    vim.fn.writefile({ past .. '\tseen', recent }, log)
    local warned = false
    vim.notify = function(message)
      warned = warned or message:find('never-loaded', 1, true) ~= nil
    end
    package.loaded.lazy = {
      plugins = function()
        return { { name = 'never-loaded', lazy = true } }
      end,
    }
    dofile(config_dir .. '/lua/config/autocmds.lua')
    vim.api.nvim_exec_autocmds('User', { pattern = 'VeryLazy' })
    assert(vim.deep_equal(vim.fn.readfile(log), { recent }), 'expired load history was retained')
    assert(warned, 'never-loaded plugin was not reported')
  end)
  vim.env.XDG_DATA_HOME, package.loaded.lazy, vim.notify = previous_data, previous_lazy, previous_notify
  vim.fn.delete(dir, 'rf')
  assert(ok, err)
end)

print('')
local total = pass_count + #errors
print(string.format('=== Results: %d tests, %d passed, %d failed ===', total, pass_count, #errors))

if #errors > 0 then
  print('')
  for _, e in ipairs(errors) do
    print('  FAIL: ' .. e)
  end
  os.exit(1)
end

os.exit(0)

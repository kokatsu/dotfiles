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

-- Without a UI, the mode message would be printed into the results
vim.o.showmode = false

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
      return clipboard_store['+']
    end,
    ['*'] = function()
      return clipboard_store['*']
    end,
  },
}

local plugin_dir = vim.fn.getcwd() .. '/config/nvim/plugin'
if vim.fn.isdirectory(plugin_dir) == 0 then
  -- selene: allow(incorrect_standard_library_use)
  io.stderr:write('ERROR: Run from the dotfiles repository root\n')
  os.exit(1)
end

local plugin_files = vim.fn.glob(plugin_dir .. '/*.lua', false, true)
vim.opt.rtp:prepend(vim.fn.getcwd() .. '/config/nvim')

print('=== Neovim Config Smoke Tests ===')
print('')

local palette = require('utils.palette')

local function with_catppuccin_flavor(flavor, fn)
  local previous = vim.env.CATPPUCCIN_FLAVOR
  vim.env.CATPPUCCIN_FLAVOR = flavor
  local ok, err = pcall(fn)
  vim.env.CATPPUCCIN_FLAVOR = previous
  if not ok then
    error(err)
  end
end

test('Catppuccin flavor defaults when the value is unset', function()
  with_catppuccin_flavor(nil, function()
    assert_true(palette.flavor() == 'mocha', 'unexpected default flavor')
  end)
end)

test('Catppuccin flavor rejects an empty value', function()
  with_catppuccin_flavor('', function()
    assert_true(palette.flavor() == 'mocha', 'empty flavor did not use the default')
  end)
end)

test('Catppuccin flavor keeps a custom value', function()
  with_catppuccin_flavor('frappe', function()
    assert_true(palette.flavor() == 'frappe', 'custom flavor was not preserved')
  end)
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
local config_dir = vim.fn.getcwd() .. '/config/nvim'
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

-- SQL helpers
local codeblock = dofile(vim.fn.getcwd() .. '/config/nvim/lua/utils/codeblock.lua')
package.loaded['utils.codeblock'] = codeblock
local sql = dofile(vim.fn.getcwd() .. '/config/nvim/lua/utils/sql.lua')

local function with_buffer(filetype, lines, cursor_line, fn)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(buf)
  vim.bo.filetype = filetype
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_win_set_cursor(0, { cursor_line, 0 })
  fn()
  vim.api.nvim_buf_delete(buf, { force = true })
end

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

test('SQL helper converts the current Markdown fenced block', function()
  with_buffer('markdown', { '```sql', 'SELECT 1;', '```' }, 2, function()
    sql.current_query_to_copy_stdout_csv()
    assert_true(
      vim.fn.getreg('+') == "COPY (\nSELECT 1\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'unexpected Markdown fenced-block output'
    )
  end)
end)

test('SQL helper refuses to guess a query outside SQL and Markdown', function()
  for _, filetype in ipairs({ '', 'text', 'python' }) do
    for _, case in ipairs({
      { lines = { 'SELECT id FROM orders', '', "WHERE status = 'pending';" }, cursor_line = 1 },
      { lines = { '```sql', 'SELECT 1;', '```' }, cursor_line = 2 },
    }) do
      with_buffer(filetype, case.lines, case.cursor_line, function()
        vim.fn.setreg('+', 'sentinel')
        sql.current_query_to_copy_stdout_csv()
        assert_true(vim.fn.getreg('+') == 'sentinel', ('clipboard changed for filetype %q'):format(filetype))
      end)
    end
  end
end)

test('SQL helper copies an explicit range outside SQL and Markdown', function()
  with_buffer('text', { 'SELECT id FROM orders', '', "WHERE status = 'pending';" }, 1, function()
    sql.to_copy_stdout_csv(1, 3)
    assert_true(
      vim.fn.getreg('+')
        == "COPY (\nSELECT id FROM orders\n\nWHERE status = 'pending'\n) TO STDOUT WITH CSV HEADER \\g 'result.csv'",
      'unexpected COPY output'
    )
  end)
end)

test('SQL helper rejects Markdown prose', function()
  with_buffer('markdown', { 'text', '', 'more text' }, 1, function()
    vim.fn.setreg('+', 'sentinel')
    sql.current_query_to_copy_stdout_csv()
    assert_true(vim.fn.getreg('+') == 'sentinel', 'clipboard changed for Markdown prose')
  end)
end)

test('<leader>yd copies every diagnostic on the cursor line', function()
  require('config.keymaps.tools')
  local copy = vim.fn.maparg('<leader>yd', 'n', false, true).callback
  with_buffer('lua', { 'one', 'two', 'three', 'four' }, 2, function()
    vim.diagnostic.set(vim.api.nvim_create_namespace('test-types'), 0, {
      { lnum = 1, col = 0, message = 'type error' },
      { lnum = 3, col = 0, message = 'other line' },
    })
    vim.diagnostic.set(vim.api.nvim_create_namespace('test-lint'), 0, {
      { lnum = 0, col = 0, end_lnum = 2, end_col = 1, message = 'lint warning' },
      { lnum = 0, col = 0, end_lnum = 1, end_col = 0, message = 'previous line' },
    })
    copy()
    local copied = vim.fn.getreg('+', 1, true)
    table.sort(copied)
    assert_true(vim.deep_equal(copied, { 'lint warning', 'type error' }), vim.inspect(copied))

    vim.diagnostic.reset(nil, 0)
    vim.fn.setreg('+', 'sentinel')
    copy()
    assert_true(vim.fn.getreg('+') == 'sentinel', 'clipboard changed without diagnostics')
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

local save_on_escape = require('config.keymaps.editor').save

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

test('ESC saves counted and block inserts in full', function()
  for keys, expected in pairs({
    ['3ix<Esc>'] = { 'xxxone', 'two' },
    ['<C-v>jI# <Esc>'] = { '# one', '# two' },
  }) do
    with_save_buffer(function(state)
      local path = state.dir .. '/insert.txt'
      vim.api.nvim_buf_set_name(0, path)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'one', 'two' })
      vim.api.nvim_feedkeys(vim.keycode(keys), 'mtx', false)
      local saved = vim.fn.readfile(path)
      assert_true(vim.deep_equal(saved, expected), ('%s: saved %s'):format(keys, vim.inspect(saved)))
    end)
  end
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
  local kakehashi = dofile(vim.fn.getcwd() .. '/config/nvim/after/lsp/kakehashi.lua')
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
  local node = dofile(config_dir .. '/after/lsp/vtsls.lua').root_dir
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
  vim.fn.mkdir(dir .. '/symlink', 'p')
  assert(vim.uv.fs_symlink(dir .. '/node/jsconfig.json', dir .. '/symlink/package.json'))
  check('symlink', {}, nil, '')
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

test('session autosave skips one-off edits such as git commit', function()
  local stub
  stub = setmetatable({}, {
    __index = function()
      return stub
    end,
    __call = function()
      return stub
    end,
  })
  local names = { 'surround', 'align', 'splitjoin', 'move', 'trailspace', 'ai', 'sessions' }
  local prev = {}
  local writes = 0
  for _, name in ipairs(names) do
    prev[name] = package.loaded['mini.' .. name]
    package.loaded['mini.' .. name] = stub
  end
  package.loaded['mini.sessions'] = {
    setup = function() end,
    write = function()
      writes = writes + 1
    end,
  }
  local file = vim.fn.tempname()
  local ok, err = pcall(function()
    local spec = dofile(vim.fn.getcwd() .. '/config/nvim/lua/plugins/editor/mini.lua')
    -- startup: the arglist when the plugin loads; later: an :args change before exit
    local function leave(startup, later)
      vim.cmd('silent! %argdelete')
      if startup then
        vim.cmd.args(startup)
      end
      spec.config()
      vim.cmd('silent! %argdelete')
      if later then
        vim.cmd.args(later)
      end
      writes = 0
      vim.api.nvim_exec_autocmds('VimLeavePre', { group = 'auto_save_session' })
      return writes
    end
    local f = vim.fn.fnameescape(file)
    assert(leave(f, f) == 0, 'overwrote the session for a file given on the command line')
    assert(leave(f) == 0, 'saved after the startup file left the arglist')
    assert(leave('. ' .. f) == 0, 'overwrote the session for mixed directory and file arguments')
    vim.v.this_session = file .. '.session'
    assert(leave(f) == 1, 'skipped saving a restored session')
    vim.v.this_session = ''
    assert(leave(nil) == 1, 'skipped saving a session started without arguments')
    assert(leave('.') == 1, 'skipped saving a session started with a directory')
    assert(leave('.', f) == 1, 'skipped saving after :args replaced the startup directory')
  end)
  vim.v.this_session = ''
  vim.cmd('silent! %argdelete')
  vim.cmd('silent! %bwipeout!')
  pcall(vim.api.nvim_del_augroup_by_name, 'auto_save_session')
  for _, name in ipairs(names) do
    package.loaded['mini.' .. name] = prev[name]
  end
  assert(ok, err)
end)

test('autocmds.lua restores the cursor except in files that Git rewrites', function()
  dofile(config_dir .. '/lua/config/autocmds.lua')
  for path, want in pairs({
    ['/repo.git/a.diff'] = 3,
    ['/repo/.git/config'] = 3,
    ['/repo/.git/COMMIT_EDITMSG'] = 1,
    ['/repo/.git/EDIT_DESCRIPTION'] = 1,
    ['/repo/.git/rebase-merge/git-rebase-todo'] = 1,
    ['/repo/.git/addp-hunk-edit.diff'] = 1,
  }) do
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, path)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = vim.filetype.match({ buf = buf })
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '1', '2', '3' })
    vim.api.nvim_buf_set_mark(buf, '"', 3, 0, {})
    vim.api.nvim_exec_autocmds('BufReadPost', { group = 'restore_cursor', buffer = buf })
    local got = vim.api.nvim_win_get_cursor(0)[1]
    vim.api.nvim_buf_delete(buf, { force = true })
    assert_true(got == want, path .. ': ' .. got)
  end
end)

for _, case in ipairs({ { 'lua', 'a' }, { 'markdown', 'a  ' } }) do
  test(string.format('autocmds.lua trims trailing whitespace on save for %s', case[1]), function()
    dofile(config_dir .. '/lua/config/autocmds.lua')
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = case[1]
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'a  ' })
    vim.api.nvim_exec_autocmds('BufWritePre', { group = 'trim_trailing_whitespace', buffer = buf })
    local got = vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1]
    vim.api.nvim_buf_delete(buf, { force = true })
    assert_true(got == case[2], vim.inspect(got))
  end)
end

test('autocmds.lua keeps trailing whitespace where .editorconfig says so', function()
  dofile(config_dir .. '/lua/config/autocmds.lua')
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  vim.fn.writefile({ 'root = true', '[*]', 'trim_trailing_whitespace = false' }, dir .. '/.editorconfig')
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, dir .. '/a.lua')
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'a  ' })
  require('editorconfig').config(buf)
  vim.api.nvim_exec_autocmds('BufWritePre', { group = 'trim_trailing_whitespace', buffer = buf })
  local got = vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1]
  vim.api.nvim_buf_delete(buf, { force = true })
  vim.fn.delete(dir, 'rf')
  assert_true(got == 'a  ', vim.inspect(got))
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

test('An external change sends didSave for the changed buffer', function()
  local previous_buf = vim.api.nvim_get_current_buf()
  local previous_get_clients = vim.lsp.get_clients
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  local current_path, changed_path = dir .. '/current.txt', dir .. '/changed.txt'
  vim.fn.writefile({ 'current' }, current_path)
  vim.fn.writefile({ 'before' }, changed_path)
  local current_buf = vim.fn.bufadd(current_path)
  local changed_buf = vim.fn.bufadd(changed_path)

  local ok, err = pcall(function()
    vim.api.nvim_set_current_buf(current_buf)
    vim.fn.bufload(changed_buf)
    vim.bo[changed_buf].autoread = true
    dofile(config_dir .. '/lua/config/autocmds.lua')

    local notifications = {}
    vim.lsp.get_clients = function(filter)
      return {
        {
          server_capabilities = { textDocumentSync = { save = { includeText = true } } },
          notify = function(_, method, params)
            notifications[#notifications + 1] = { bufnr = filter.bufnr, method = method, params = params }
          end,
        },
      }
    end

    -- kqueue はイベントループが回るまで監視を登録しない
    vim.wait(10)
    vim.fn.writefile({ 'changed externally' }, changed_path)
    vim.wait(5000, function()
      return #notifications > 0
    end, 10)

    assert_true(vim.api.nvim_get_current_buf() == current_buf, 'autoread switched the current buffer')
    assert_true(#notifications == 1, 'expected exactly one LSP notification')
    local notification = notifications[1]
    assert_true(
      notification.bufnr == changed_buf,
      'notified the current buffer client instead of the changed buffer client'
    )
    assert_true(notification.method == 'textDocument/didSave', 'wrong LSP method')
    assert_true(notification.params.textDocument.uri == vim.uri_from_bufnr(changed_buf), 'wrong document URI')
    assert_true(notification.params.text == 'changed externally\n', 'notification did not contain the reloaded text')
  end)

  vim.lsp.get_clients = previous_get_clients
  vim.api.nvim_set_current_buf(previous_buf)
  vim.api.nvim_buf_delete(current_buf, { force = true })
  vim.api.nvim_buf_delete(changed_buf, { force = true })
  vim.fn.delete(dir, 'rf')
  assert(ok, err)
end)

test('External didSave respects client capabilities and the original line endings', function()
  local previous_get_clients = vim.lsp.get_clients
  dofile(config_dir .. '/lua/config/autocmds.lua')
  with_buffer('text', { 'first', 'second' }, 1, function()
    local buf = vim.api.nvim_get_current_buf()
    vim.bo[buf].fileformat = 'dos'
    vim.bo[buf].endofline = false

    local calls = {}
    local function client(name, sync)
      return {
        server_capabilities = { textDocumentSync = sync },
        notify = function(_, method, params)
          calls[name] = { method = method, params = params }
        end,
      }
    end
    vim.lsp.get_clients = function()
      return {
        client('with_text', { save = { includeText = true } }),
        client('without_text', { save = true }),
        client('disabled', { save = false }),
        client('unsupported', 2),
      }
    end
    local ok, err = pcall(vim.api.nvim_exec_autocmds, 'FileChangedShellPost', { buffer = buf, modeline = false })
    vim.lsp.get_clients = previous_get_clients
    assert(ok, err)
    assert_true(calls.with_text and calls.with_text.params.text == 'first\r\nsecond', 'document line endings changed')
    assert_true(calls.without_text and calls.without_text.params.text == nil, 'sent text without includeText')
    assert_true(not calls.disabled and not calls.unsupported, 'sent didSave to a client without save support')
  end)
end)

test('Clipboard sync preserves the shape of a rectangular yank and paste', function()
  dofile(config_dir .. '/lua/config/autocmds.lua')
  with_buffer('text', { 'abc', 'def' }, 1, function()
    local block_type = '\0222'
    vim.cmd.normal({ args = { '\022jly' }, bang = true })
    local copied = vim.fn.getreginfo('+')
    assert_true(copied.regtype == block_type, 'clipboard lost the block width')
    assert_true(vim.deep_equal(copied.regcontents, { 'ab', 'de' }), 'clipboard lost the selected columns')

    vim.cmd.normal({ args = { 'dd' }, bang = true })
    vim.api.nvim_exec_autocmds('FocusGained', { modeline = false })
    assert_true(vim.fn.getreg('"') == 'abc\n', 'focusing restored the last yank over the deleted line')

    vim.fn.setreg('+', { 'XY', 'ZW' }, block_type)
    vim.api.nvim_exec_autocmds('FocusGained', { modeline = false })
    local received = vim.fn.getreginfo('"')
    assert_true(received.regtype == block_type, 'focus sync lost the external block width')
    assert_true(vim.deep_equal(received.regcontents, { 'XY', 'ZW' }), 'focus sync lost the external block content')
    vim.cmd.normal({ args = { 'P' }, bang = true })
    assert_true(
      vim.deep_equal(vim.api.nvim_buf_get_lines(0, 0, -1, false), { 'XYdef', 'ZW' }),
      'external block did not paste as columns'
    )
  end)
end)

test('vim.ui.open on WSL runs wsl-open with the URL as its own argument', function()
  local log = vim.fn.tempname()
  local bin = vim.fn.tempname()
  vim.fn.mkdir(bin, 'p')
  vim.fn.writefile({ '#!/bin/sh', 'printf "%s\\n" "$#" "$@" >"' .. log .. '"' }, bin .. '/wsl-open')
  vim.fn.setfperm(bin .. '/wsl-open', 'rwx------')
  local path = vim.env.PATH
  vim.env.PATH = bin .. ':' .. path
  local ok, err = pcall(function()
    local open = require('utils.windows').open_with_wsl_open(vim.ui.open)
    local url = 'https://example.com/a|b?c=1&d=2'
    for _ = 1, 2 do
      local cmd = assert(open(url))
      cmd:wait(2000)
      local got = vim.fn.readfile(log)
      assert(vim.deep_equal(got, { '1', url }), vim.inspect(got))
    end
    local cmd = assert(open(url, { cmd = { 'true' } }))
    assert(cmd.cmd[1] == 'true', 'overrode an explicit cmd')
  end)
  vim.env.PATH = path
  vim.fn.delete(bin, 'rf')
  vim.fn.delete(log)
  assert(ok, err)
end)

test('xsel preserves the register type only for the current Neovim copy', function()
  local provider = require('utils.windows').xsel_clipboard()
  local systemlist = vim.fn.systemlist
  systemlist({ 'true' })
  local clipboard
  vim.fn.systemlist = function(cmd, input, keepempty)
    assert_true(cmd[1] == 'xsel' and keepempty == 1, 'unexpected clipboard command')
    if cmd[2] == '-ib' then
      clipboard = vim.deepcopy(input)
      return {}
    end
    assert_true(cmd[2] == '-ob', 'unexpected clipboard read')
    return vim.deepcopy(clipboard)
  end
  local ok, err = pcall(function()
    local block = { 'ab', 'de', '' }
    provider.copy['+'](block, 'b')
    assert_true(vim.deep_equal(provider.paste['+'](), { block, 'b' }), 'xsel lost the saved block type')

    clipboard = { 'external', '' }
    assert_true(vim.deep_equal(provider.paste['+'](), clipboard), 'xsel assigned a stale type to an external copy')
    clipboard = block
    assert_true(vim.deep_equal(provider.paste['+'](), block), 'xsel recovered stale type after an external copy')
  end)
  vim.fn.systemlist = systemlist
  assert(ok, err)
end)

test('A refused quit leaves the terminal split and its job running', function()
  local previous_hidden = vim.o.hidden
  local original_win = vim.api.nvim_get_current_win()
  vim.cmd.new()
  local edit_win = vim.api.nvim_get_current_win()
  local edit_buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_close(original_win, true)
  vim.cmd.new()
  local terminal_win = vim.api.nvim_get_current_win()
  local terminal_buf = vim.api.nvim_get_current_buf()
  local job = vim.fn.jobstart({ 'sleep', '30' }, { term = true })

  local ok, err = pcall(function()
    assert_true(job > 0, 'terminal job did not start')
    vim.o.hidden = false
    vim.api.nvim_set_current_win(edit_win)
    vim.api.nvim_buf_set_lines(edit_buf, 0, -1, false, { 'unsaved' })
    dofile(config_dir .. '/lua/config/autocmds.lua')
    local quit_ok, quit_error = pcall(vim.cmd.quit)
    assert_true(not quit_ok and tostring(quit_error):find('E37:', 1, true), 'expected quit to report unsaved changes')
    assert_true(vim.api.nvim_win_is_valid(terminal_win), 'refused quit closed the terminal split')
    assert_true(vim.fn.jobwait({ job }, 0)[1] == -1, 'refused quit stopped the terminal job')

    vim.bo[edit_buf].modified = false
    vim.api.nvim_exec_autocmds('QuitPre', { group = 'close_special_windows_on_quit', modeline = false })
    assert_true(
      vim.api.nvim_win_is_valid(terminal_win),
      'quit cleanup closed the terminal split without unsaved changes'
    )
  end)

  vim.o.hidden = previous_hidden
  if job > 0 then
    vim.fn.jobstop(job)
  end
  vim.api.nvim_buf_delete(terminal_buf, { force = true })
  vim.api.nvim_buf_delete(edit_buf, { force = true })
  assert(ok, err)
end)

test('Quit cleanup closes help despite scratch text and a float', function()
  local original_win = vim.api.nvim_get_current_win()
  vim.cmd.new()
  local edit_win = vim.api.nvim_get_current_win()
  local edit_buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_close(original_win, true)
  local scratch = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { 'notification' })
  local float = vim.api.nvim_open_win(scratch, false, { relative = 'editor', row = 1, col = 1, width = 10, height = 1 })
  vim.cmd('help help')
  local help_win = vim.api.nvim_get_current_win()

  local ok, err = pcall(function()
    vim.api.nvim_set_current_win(edit_win)
    dofile(config_dir .. '/lua/config/autocmds.lua')
    vim.api.nvim_exec_autocmds('QuitPre', { group = 'close_special_windows_on_quit', modeline = false })
    assert_true(not vim.api.nvim_win_is_valid(help_win), 'help window survived quit cleanup')
    assert_true(vim.api.nvim_win_is_valid(float), 'quit cleanup closed the float')
  end)

  if vim.api.nvim_win_is_valid(help_win) then
    vim.api.nvim_win_close(help_win, true)
  end
  vim.api.nvim_buf_delete(scratch, { force = true })
  vim.api.nvim_buf_delete(edit_buf, { force = true })
  assert(ok, err)
end)

test('Quit cleanup leaves help in another tab', function()
  local edit_win = vim.api.nvim_get_current_win()
  vim.cmd('tab help help')
  local help_win = vim.api.nvim_get_current_win()

  local ok, err = pcall(function()
    vim.api.nvim_set_current_win(edit_win)
    dofile(config_dir .. '/lua/config/autocmds.lua')
    vim.api.nvim_exec_autocmds('QuitPre', { group = 'close_special_windows_on_quit', modeline = false })
    assert_true(vim.api.nvim_win_is_valid(help_win), 'quit cleanup closed help in another tab')
  end)

  if vim.api.nvim_win_is_valid(help_win) then
    vim.api.nvim_win_close(help_win, true)
  end
  assert(ok, err)
end)

test('Quit cleanup keeps help while another tab has an edit window', function()
  local other_edit_win = vim.api.nvim_get_current_win()
  vim.cmd.tabnew()
  local edit_win = vim.api.nvim_get_current_win()
  local edit_buf = vim.api.nvim_get_current_buf()
  vim.cmd('help help')
  local help_win = vim.api.nvim_get_current_win()

  local ok, err = pcall(function()
    vim.api.nvim_set_current_win(edit_win)
    dofile(config_dir .. '/lua/config/autocmds.lua')
    vim.api.nvim_exec_autocmds('QuitPre', { group = 'close_special_windows_on_quit', modeline = false })
    assert_true(vim.api.nvim_win_is_valid(help_win), 'quit cleanup closed help while another tab has an edit window')
  end)

  vim.api.nvim_set_current_win(other_edit_win)
  vim.cmd.tabonly()
  if vim.api.nvim_buf_is_valid(edit_buf) then
    vim.api.nvim_buf_delete(edit_buf, { force = true })
  end
  assert(ok, err)
end)

test('Markdown continues bullets, tasks, and quotes on a new line', function()
  local cases = {
    { '- item', '- next' },
    { '  - nested', '  - next' },
    { '- [ ] task', '- [ ] next' },
    { '- [x] done', '- next' },
    { '> quote', '> next' },
    { 'plain', 'next' },
  }
  for _, case in ipairs(cases) do
    with_buffer('markdown', { case[1] }, 1, function()
      dofile(config_dir .. '/after/ftplugin/markdown.lua')
      for _, keys in ipairs({ 'A<CR>next<Esc>', 'onext<C-c>' }) do
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { case[1] })
        vim.api.nvim_feedkeys(vim.keycode(keys), 'mtx', false)
        local line = vim.api.nvim_buf_get_lines(0, 1, 2, false)[1]
        assert(line == case[2], ('%s %s: got %s'):format(keys, case[1], vim.inspect(line)))
      end
    end)
  end
end)

test('Markdown formatting keeps list items separate after typing', function()
  local cases = {
    { { '- A', '- B' }, { '- A', '- B' } },
    { { '- [ ] A', '- [ ] B' }, { '- [ ] A', '- [ ] B' } },
    { { '> A', '> B' }, { '> A B' } },
  }
  for _, case in ipairs(cases) do
    with_buffer('markdown', case[1], 1, function()
      vim.cmd('runtime! ftplugin/markdown.vim')
      dofile(config_dir .. '/after/ftplugin/markdown.lua')
      for _, leave in ipairs({ '<Esc>', '<C-c>' }) do
        for _, operator in ipairs({ 'gqG', 'gwG' }) do
          vim.api.nvim_buf_set_lines(0, 0, -1, false, case[1])
          vim.api.nvim_feedkeys(vim.keycode('oX' .. leave .. 'ddgg' .. operator), 'mtx', false)
          local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
          assert(vim.deep_equal(lines, case[2]), ('%s %s: got %s'):format(leave, operator, vim.inspect(lines)))
        end
      end
    end)
  end
end)

test('Markdown aligns wrapped list lines with the item text', function()
  for prefix, indent in pairs({ ['- '] = 2, ['  - '] = 4, ['- [ ] '] = 6, ['1. '] = 3 }) do
    with_buffer('markdown', { prefix .. ('word '):rep(60) }, 1, function()
      dofile(config_dir .. '/after/ftplugin/markdown.lua')
      vim.cmd.redraw()
      local start = vim.fn.screenpos(0, 1, 1)
      local wrapped
      for col = 1, vim.fn.col('$') - 1 do
        local pos = vim.fn.screenpos(0, 1, col)
        if pos.row > start.row then
          wrapped = pos.col - start.col
          break
        end
      end
      assert(wrapped == indent, ('%q: got %s'):format(prefix, tostring(wrapped)))
    end)
  end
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

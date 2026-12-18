local test = require('base_tools.test')
local root, project, file
test.before_each(function(t)
  root = t:tempdir()
  project = root .. '/project'
  vim.fn.mkdir(project, 'p')
  file = t:write_file(project .. '/one.txt', { 'persistent content' })
end)

local function options(opts)
  return vim.tbl_extend('force', { directory = root .. '/store', auto_save = true }, opts or {})
end

local function launch(t, opts, args, cwd)
  return t:terminal({
    cwd = cwd or project,
    args = args,
    init = "require('workspace_tools').setup(vim.json.decode(vim.env.WORKSPACE_OPTS))",
    env = { WORKSPACE_OPTS = vim.json.encode(options(opts)) },
  })
end

local function records()
  return vim.fn.glob(root .. '/store/*.json', false, true)
end

local function seed(t)
  local term = launch(t)
  term:command('edit one.txt')
  term:close()
  local files = records()
  test.eq(1, #files, 'VimLeavePre did not save')
  local data = vim.json.decode(table.concat(vim.fn.readfile(files[1]), '\n'))
  test.eq('base64', data.session_encoding)
  return files[1], data.id
end

test.it('leaves startup restore disabled by default', function(t)
  seed(t)
  local term = launch(t)
  test.truthy(term:lua("return require('workspace_tools').status().active == nil"))
end)

for _, kind in ipairs({ 'startup', 'directory argument', 'late setup' }) do
  test.it('restores the saved workspace on ' .. kind, function(t)
    local _, id = seed(t)
    local term
    if kind == 'late setup' then
      term = t:terminal({ cwd = project })
      term:lua("require('workspace_tools').setup(...)", options({ auto_restore = true }))
    elseif kind == 'directory argument' then
      term = launch(t, { auto_restore = true, suppressed_dirs = { root } }, { project }, root)
    else
      term = launch(t, { auto_restore = true })
    end
    term:wait(function()
      return term:lua("local a=require('workspace_tools').status().active; return a and a.id") == id
    end, 'Workspace did not restore')
    test.eq(file, term:eval('expand("%:p")'))
  end)
end

test.it('cancels then confirms deletion without recreating the record on exit', function(t)
  local record = seed(t)
  local term = launch(t, { auto_restore = true })
  term:wait_text('persistent content')
  for _, key in ipairs({ '<CR>', 'y' }) do
    term:command('WorkspaceTools delete')
    term:wait_text('Delete workspace')
    local dialog = term:eval('win_getid()')
    test.truthy(term:lua("return vim.api.nvim_win_get_config(0).relative ~= ''"))
    if key == 'y' then
      term:type(key)
    else
      term:press(key)
    end
    term:wait(function()
      return term:eval('win_getid()') ~= dialog
    end)
    test.eq(key == '<CR>' and 1 or 0, vim.fn.filereadable(record))
  end
  term:close()
  test.eq(0, vim.fn.filereadable(record))
end)

test.it('does not overwrite a failed restore when exiting', function(t)
  local record, id = seed(t)
  local term = launch(t)
  term:command('edit one.txt')
  term:lua(function(entry_id)
    local store = require('workspace_tools.store')
    local entry = assert(store.read(entry_id))
    entry.session = 'invalid session command\n'
    store.write(entry)
    assert(not require('workspace_tools').restore(entry))
  end, id)
  term:close()
  local data = vim.json.decode(table.concat(vim.fn.readfile(record), '\n'))
  test.eq('invalid session command\n', vim.base64.decode(data.session))
end)

for _, kind in ipairs({ 'suppressed', 'stopped', 'file argument' }) do
  test.it('skips exit save for ' .. kind, function(t)
    local opts = kind == 'suppressed' and { suppressed_dirs = { project } } or {}
    local term = launch(t, opts, kind == 'file argument' and { file } or {})
    term:command('edit one.txt')
    if kind == 'stopped' then
      term:command('WorkspaceTools stop')
    end
    term:close()
    test.eq({}, records())
  end)
end
test.run()

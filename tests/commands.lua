local test = require('base_tools.test')
local helpers = dofile('tests/helpers.lua')
local api = vim.api
vim.cmd('runtime! plugin/*.lua')
assert(vim.fn.exists(':WorkspaceTools') == 0, 'runtime scripts registered a command before setup')
local workspace = require('workspace_tools')
local store = require('workspace_tools.store')
local config = require('workspace_tools.config')

test.it('respects existing and replacement commands', function(t)
  assert(vim.fn.exists(':WorkspaceTools') == 0, 'require registered a command before setup')
  assert(not package.loaded['workspace_tools.commands'], 'require loaded the command module before setup')
  t:defer(function()
    pcall(api.nvim_del_user_command, 'WorkspaceTools')
  end)
  local user_command_runs = 0
  api.nvim_create_user_command('WorkspaceTools', function()
    user_command_runs = user_command_runs + 1
  end, {})
  local options = config:get()
  local ok, err = pcall(workspace.setup, { auto_save = false })
  assert(not ok and err:find('Command already exists: WorkspaceTools', 1, true), err)
  assert(vim.deep_equal(config:get(), options) and not workspace.status().initialized)
  vim.cmd('WorkspaceTools')
  assert(user_command_runs == 1, 'setup replaced an existing command')
  api.nvim_del_user_command('WorkspaceTools')
  helpers.workspace(t)
  api.nvim_create_user_command('WorkspaceTools', function()
    user_command_runs = user_command_runs + 1
  end, { force = true })
  workspace.dispose()
  vim.cmd('WorkspaceTools')
  assert(user_command_runs == 2, 'dispose removed a replacement command')
  api.nvim_del_user_command('WorkspaceTools')
end)

test.it('registers one command and announces readiness once', function(t)
  local ready = 0
  local id = api.nvim_create_autocmd('User', {
    pattern = 'WorkspaceToolsReady',
    callback = function()
      ready = ready + 1
    end,
  })
  t:defer(function()
    api.nvim_del_autocmd(id)
  end)
  local project = helpers.workspace(t)
  assert(ready == 1, 'the first setup must announce readiness')
  local commands = api.nvim_get_commands({})
  assert(commands.WorkspaceTools)
  for _, name in ipairs({ 'Save', 'Restore', 'Search', 'Last', 'Delete', 'Stop', 'Start', 'Info' }) do
    assert(not commands['Workspace' .. name], 'registered a legacy top-level command')
  end
  workspace.setup({ directory = project.directory, auto_save = false })
  assert(vim.deep_equal(api.nvim_get_commands({}).WorkspaceTools, commands.WorkspaceTools))
  assert(ready == 1, 'an unchanged setup must not announce readiness again')
  workspace.setup({ directory = project.directory, auto_save = false, suppressed_dirs = {} })
  test.eq(2, ready, 'changed setup must announce readiness')
  assert(not package.loaded['selection_tools.command_menu'], 'startup loaded the optional command menu')
end)

test.it('completes subcommands', function(t)
  helpers.workspace(t)
  local candidates = vim.fn.getcompletion('WorkspaceTools ', 'cmdline')
  assert(
    vim.deep_equal(
      candidates,
      { 'save', 'restore', 'search', 'last', 'delete', 'delete!', 'stop', 'start', 'info', 'info_all', 'menu' }
    )
  )
  assert(vim.deep_equal(vim.fn.getcompletion('WorkspaceTools re', 'cmdline'), { 'restore' }))
end)

test.it('confirms the original target even after switching projects', function(t)
  local project = helpers.workspace(t).cwd
  local display = require('workspace_tools.display')
  local other = project .. '/other'
  vim.fn.mkdir(other, 'p')
  local name = string.rep('a', 64)
  local default = assert(workspace.save())
  local selected = assert(workspace.save({ name = name }))
  local body
  t:stub(vim, 'notify', function(_, level, opts)
    assert(level == vim.log.levels.INFO and opts.filetype == 'lua')
    body = opts.body
  end)
  vim.cmd('WorkspaceTools info')
  assert(body == vim.inspect(display.metadata(selected)), 'info should display only the active workspace metadata')
  local confirm
  local select = require('base_tools.select')
  t:stub(select, 'confirm', function(opts, on_choice)
    assert(opts.prompt == 'Delete workspace ' .. name .. '?')
    assert(opts.yes_label == 'Delete' and opts.no_label == 'Cancel')
    confirm = on_choice
  end)
  vim.cmd('WorkspaceTools delete ' .. name)
  api.nvim_set_current_dir(other)
  local active = assert(workspace.save({ name = name }))
  assert(confirm, 'delete must prompt for a hex-shaped workspace name')
  confirm(true)
  assert(not store.read(selected.id) and store.read(active.id))
  api.nvim_set_current_dir(project)
  vim.cmd('WorkspaceTools info')
  assert(
    body == vim.inspect(display.metadata(default)),
    'info should use the unnamed workspace in the current directory'
  )
  vim.cmd('WorkspaceTools info_all')
  assert(body:find(default.id, 1, true) and body:find(active.id, 1, true))
  assert(body:find('state = {', 1, true) and body:find('records = {', 1, true))
end)

test.it('shows readable dates and only relativizes files under the project', function(t)
  local project = helpers.workspace(t).cwd
  local notify = t:stub(vim, 'notify')
  local inside, sibling, elsewhere =
    project .. '/inside.lua', project .. '-other/outside.lua', t:tempdir() .. '/outside.lua'
  for _, path in ipairs({ inside, sibling, elsewhere }) do
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    vim.fn.writefile({ 'return {}' }, path)
    vim.cmd('silent edit ' .. vim.fn.fnameescape(path))
  end
  local inspected = assert(workspace.save({ name = 'inspect' }))
  vim.cmd('WorkspaceTools info')
  local body = notify.calls[1][3].body
  assert(body:find('inside.lua', 1, true), 'a project file must stay listed')
  assert(not body:find(store.normalize(inside), 1, true), 'a project file must be shown relative to the project')
  assert(body:find(store.normalize(sibling), 1, true), 'a sibling directory sharing the prefix must stay absolute')
  assert(body:find(store.normalize(elsewhere), 1, true), 'a file outside the project must stay absolute')
  assert(body:find(os.date('%Y-%m-%d %H:%M:%S', inspected.updated_at), 1, true), 'timestamps must be readable')
  assert(body:find('created_at = "', 1, true), 'timestamps must not stay numeric')
end)

test.it('formats each record relative to its own directory', function(t)
  local project = helpers.workspace(t).cwd
  local notify = t:stub(vim, 'notify')
  local other = project .. '/other'
  vim.fn.mkdir(other, 'p')
  api.nvim_set_current_dir(other)
  local other_file = other .. '/other.lua'
  vim.fn.writefile({ 'return {}' }, other_file)
  vim.cmd('silent edit ' .. vim.fn.fnameescape(other_file))
  local other_saved = assert(workspace.save({ name = 'inspect-other' }))
  api.nvim_set_current_dir(project)
  vim.cmd('WorkspaceTools info_all')
  local body = notify.calls[1][3].body
  assert(
    body:find(os.date('%Y-%m-%d %H:%M:%S', other_saved.updated_at), 1, true),
    'info_all must format the timestamps of every record'
  )
  assert(body:find('other.lua', 1, true), 'a record must list its own files')
  assert(not body:find(store.normalize(other_file), 1, true), 'a record must not show its own files as absolute')
  assert(not body:find('other/other.lua', 1, true), 'a record must be relative to its own directory')
end)

test.it('keeps automation disabled after cancelling and inspecting the menu', function(t)
  helpers.workspace(t)
  workspace.disable()
  local picked
  t:stub(vim.ui, 'select', function(items, opts, on_choice)
    assert(opts.prompt == 'WorkspaceTools')
    assert(#items == 9)
    local by_id = {}
    for _, item in ipairs(items) do
      assert(item.label ~= item.id)
      by_id[item.id] = item
    end
    assert(by_id.delete and not by_id['delete!'])
    assert(by_id.info and by_id.info_all)
    if picked then
      on_choice(by_id[picked])
    else
      on_choice(nil)
    end
  end)
  vim.cmd('WorkspaceTools')
  assert(not workspace.status().initialized, 'cancelling the menu resumed automatic operations')
  picked = 'info_all'
  t:stub(vim, 'notify', function(_, level, opts)
    assert(level == vim.log.levels.INFO and opts.filetype == 'lua')
    assert(opts.body:find('initialized = false', 1, true))
  end)
  vim.cmd('WorkspaceTools menu')
  assert(not workspace.status().initialized, 'inspecting resumed automatic operations')
end)

test.it('allows manual operations without restarting automation', function(t)
  helpers.workspace(t)
  workspace.disable()
  t:stub(vim, 'notify')
  local configured = config:get()
  local after_disable = assert(workspace.save({ name = 'after-disable' }))
  assert(not workspace.status().initialized, 'manual save resumed automatic operations')
  assert(vim.deep_equal(config:get(), configured), 'manual save reset the configuration')
  assert(vim.fn.exists('#WorkspaceTools') == 0, 'manual save recreated handlers')
  workspace.search({ picker = function() end })
  assert(not workspace.status().initialized, 'manual search resumed automatic operations')
  assert(workspace.delete({ id = after_disable.id }))
  assert(not workspace.status().initialized, 'manual delete resumed automatic operations')
  assert(vim.deep_equal(config:get(), configured), 'manual delete reset the configuration')
end)

test.it('warns about missing records with actionable messages', function(t)
  local a = helpers.workspace(t).cwd
  local function notification(command)
    local notify = t:stub(vim, 'notify')
    vim.cmd(command)
    notify:restore()
    test.eq(1, notify:count(), 'expected one notification for ' .. command)
    local args = notify.calls[1]
    return { message = args[1], level = args[2], opts = args[3] }
  end

  -- Missing records are actionable warnings without Lua source paths or line numbers.
  for _, command in ipairs({
    'WorkspaceTools restore',
    'WorkspaceTools restore missing name',
    'WorkspaceTools delete',
    'WorkspaceTools delete! missing name',
    'WorkspaceTools last',
    'WorkspaceTools info',
  }) do
    local result = notification(command)
    assert(result.level == vim.log.levels.WARN, command .. ' should warn')
    assert(result.opts.title == 'workspace-tools' and result.opts.markdown == true)
    local body = result.opts.body
    assert(result.opts.source == 'workspace-tools.nvim')
    assert(result.message == 'workspace-tools.nvim: ' .. body, 'native message should identify its source')
    assert(body:find('No saved workspace', 1, true))
    assert(body:find(':Workspace', 1, true), 'missing action hint')
    assert(not body:find('.lua:', 1, true), 'Lua source location leaked')
    if command ~= 'WorkspaceTools last' then
      assert(body:find(require('workspace_tools.notify').code(a), 1, true), 'missing highlighted directory')
    end
    if command:find('missing name', 1, true) then
      assert(body:find('missing name', 1, true), 'missing workspace name')
    end
  end
  assert(
    notification('WorkspaceTools restore').opts.body:find('`:WorkspaceTools save`', 1, true),
    'command should use Markdown code'
  )
  local info = notification('WorkspaceTools info_all')
  assert(info.level == vim.log.levels.INFO)
  assert(info.opts.title == 'workspace-tools.nvim' and info.opts.source == 'workspace-tools.nvim')
  assert(info.opts.filetype == 'lua' and info.opts.body:find('state = {', 1, true))
  assert(info.message == 'workspace-tools.nvim: ' .. info.opts.body)
  local absent, message, level = workspace.restore({ id = store.id(a, 'deleted') })
  assert(not absent and level == vim.log.levels.WARN and message and message:find('with ID', 1, true))

  -- An ID-shaped target that matches nothing is reported as an ID, not as a name.
  local absent_id, id_message, id_level = workspace.restore(string.rep('f', 64))
  assert(not absent_id and id_level == vim.log.levels.WARN)
  assert(id_message and id_message:find('with ID or name', 1, true), id_message)
end)

test.it('blocks automatic saves after an invalid restore', function(t)
  helpers.workspace(t)
  local broken = assert(workspace.save({ name = 'broken' }))
  broken.session = 'invalid vimscript command'
  store.write(broken)
  local notify = t:stub(vim, 'notify')
  vim.cmd('WorkspaceTools restore broken')
  test.eq(vim.log.levels.ERROR, notify.calls[1][2])
  local entry, err = workspace.restore(broken.id)
  assert(not entry and err and workspace.status().blocked)
  assert(vim.g.SessionLoad == nil)
end)

test.it('completes multiword names and supports cancelled and forced deletion', function(t)
  local a = helpers.workspace(t).cwd
  vim.cmd('WorkspaceTools save command  name')
  local command_id = store.id(store.normalize(a), 'command  name')
  assert(store.read(command_id))
  local completed = vim.fn.getcompletion('WorkspaceTools restore comm', 'cmdline')
  assert(vim.deep_equal(completed, { [[command\ \ name]] }), vim.inspect(completed))
  vim.cmd('WorkspaceTools restore ' .. completed[1])
  assert(workspace.status().active.id == command_id)

  local origin = vim.api.nvim_get_current_win()
  vim.cmd('WorkspaceTools delete command  name')
  local dialog = vim.api.nvim_get_current_win()
  assert(dialog ~= origin and store.read(command_id), 'delete must wait for confirmation')
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  assert(text:find('Delete workspace command  name?', 1, true) and text:match('Delete %(y%)%s+Cancel %(n%)'))
  assert(vim.fn.maparg('<CR>', 'n', false, true).callback)()
  assert(store.read(command_id))
  assert(not vim.api.nvim_win_is_valid(dialog) and vim.api.nvim_get_current_win() == origin)
  vim.cmd('WorkspaceTools delete! command  name')
  assert(not store.read(command_id))
  assert(workspace.status().stopped)
  vim.cmd('WorkspaceTools start')
  assert(not workspace.status().stopped)
  vim.cmd('WorkspaceTools stop')
  assert(workspace.status().stopped)
end)

test.run()

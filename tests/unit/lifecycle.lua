local test = require('base_tools.test')
local helpers = dofile('tests/helpers.lua')
local workspace = require('workspace_tools')
local store = require('workspace_tools.store')
local project, notifications

test.before_each(function(t)
  project = helpers.workspace(t, { auto_save = true })
  helpers.edit('one.txt')
  notifications = t:stub(require('workspace_tools.notify'), 'send')
  t:stub(vim.api, 'nvim_list_uis', function()
    return { {} }
  end)
end)

local function exit(event)
  vim.api.nvim_exec_autocmds(event or 'VimLeavePre', { group = 'WorkspaceTools' })
  return workspace.status()
end

test.it('coalesces exit events for less than half a second', function(t)
  local micros = 0
  t:stub(vim.uv, 'gettimeofday', function()
    return 1700000000, micros
  end)
  local writes = t:spy(store, 'write')
  local status = exit('QuitPre')
  local entry = assert(store.read(store.id(project.cwd, '')))
  test.eq({ project.cwd .. '/one.txt' }, entry.files)
  test.is_nil(status.last_skip_reason)
  test.is_nil(status.last_error)
  test.eq(1, writes:count())
  micros = 499999
  exit()
  test.eq(1, writes:count())
  micros = 500000
  exit()
  test.eq(2, writes:count())
end)

test.it('does not save when closing a single split', function()
  vim.cmd('split two.txt')
  exit('QuitPre')
  test.is_nil(store.read(store.id(project.cwd, '')))
end)

local skips = {
  stopped = function()
    workspace.stop()
  end,
  no_ui = function(t)
    t:stub(vim.api, 'nvim_list_uis', function()
      return {}
    end)
  end,
  suppressed_directory = function()
    workspace.setup({ directory = project.directory, auto_save = true, suppressed_dirs = { project.cwd } })
  end,
  no_files = function()
    vim.bo.buflisted = false
  end,
}
for _, reason in ipairs({ 'stopped', 'no_ui', 'suppressed_directory', 'no_files' }) do
  test.it('reports an exit skip for ' .. reason, function(t)
    skips[reason](t)
    test.eq(reason, exit().last_skip_reason)
    test.is_nil(store.read(store.id(project.cwd, '')))
    if reason == 'stopped' then
      test.is_nil(store.read_diagnostic())
    end
  end)
end

test.it('persists provider cancellation', function(t)
  helpers.provider(t, {
    name = 'cancel',
    before_save = function(ctx)
      if ctx.reason == 'exit_save' then
        ctx.cancelled = true
      end
    end,
  })
  test.eq('cancelled', exit().last_skip_reason)
  test.eq('cancelled', store.read_diagnostic().reason)
end)

test.it('notifies on capture failure and clears diagnostics after manual save', function()
  workspace.setup({ directory = project.directory, auto_save = true, sessionoptions = 'invalid' })
  local err = exit().last_error
  assert(err and err ~= '')
  test.eq(1, notifications:count())
  test.eq(err, store.read_diagnostic().error)
  workspace.setup({ directory = project.directory, auto_save = true })
  assert(workspace.save())
  test.is_nil(workspace.status().last_error)
  test.is_nil(store.read_diagnostic())
end)

local function health_messages(t, level)
  local messages = {}
  for _, name in ipairs({ 'start', 'ok', 'info', 'warn', 'error' }) do
    t:stub(vim.health, name, function(message)
      if name == level then
        table.insert(messages, message)
      end
    end)
  end
  require('workspace_tools.health').check()
  return table.concat(messages, '\n')
end

test.it('includes the plugin version in the health heading', function(t)
  test.eq('workspace-tools.nvim ' .. workspace.version, health_messages(t, 'start'))
end)

test.it('reports paused automation in health', function(t)
  workspace.stop()
  test.contains(health_messages(t, 'warn'), 'paused after a workspace was deleted or stopped')
end)

test.it('distinguishes current and persisted skips in health', function(t)
  skips.no_ui(t)
  exit()
  store.write_diagnostic({ time = os.time(), reason = 'file_arguments' })
  local info = health_messages(t, 'info')
  test.contains(info, 'last automatic save was skipped')
  test.contains(info, 'last recorded automatic save was skipped')
end)

local function redirect(t, destination)
  helpers.provider(t, {
    name = 'redirect',
    before_save = function(ctx)
      if ctx.reason == 'exit_save' then
        vim.api.nvim_set_current_dir(destination)
      end
    end,
  })
end

test.it('uses the provider-selected directory only for exit saves', function(t)
  local destination = t:tempdir()
  redirect(t, destination)
  local reasons = {}
  workspace.setup({
    directory = project.directory,
    auto_save = true,
    hooks = { pre_save = {
      function(_, ctx)
        table.insert(reasons, ctx.reason)
      end,
    } },
  })
  test.eq(project.cwd, assert(workspace.save()).cwd)
  test.eq(destination, exit().active.cwd)
  test.eq({ 'manual_save', 'exit_save' }, reasons)
  assert(store.read(store.id(destination, '')))
end)

test.it('checks suppression after redirection before running hooks', function(t)
  local suppressed = t:tempdir()
  redirect(t, suppressed)
  local called = false
  workspace.setup({
    directory = project.directory,
    auto_save = true,
    suppressed_dirs = { suppressed },
    hooks = { pre_save = {
      function()
        called = true
      end,
    } },
  })
  test.eq('suppressed_directory', exit().last_skip_reason)
  test.falsy(called)
  test.is_nil(store.read(store.id(suppressed, '')))
  test.eq(0, notifications:count())
end)

test.run()

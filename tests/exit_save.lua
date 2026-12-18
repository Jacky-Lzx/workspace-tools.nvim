local test = require('base_tools.test')

test.it('coalesces exit saves and reports failures', function()
  local root = vim.fn.getcwd()
  vim.opt.rtp:prepend(root)
  local workspace = require('workspace_tools')
  local store = require('workspace_tools.store')
  local health = require('workspace_tools.health')
  local notify = require('workspace_tools.notify')
  local temp = store.normalize(assert(vim.env.WORKSPACE_TEST_DIR))
  local project = temp .. '/exit-project'
  vim.fn.mkdir(project, 'p')
  vim.fn.writefile({ 'one' }, project .. '/one.txt')
  vim.fn.writefile({ 'two' }, project .. '/two.txt')
  vim.api.nvim_set_current_dir(project)

  local notifications = {}
  local send = notify.send
  ---@diagnostic disable-next-line: duplicate-set-field
  notify.send = function(message, level)
    notifications[#notifications + 1] = { message = message, level = level }
  end
  local list_uis = vim.api.nvim_list_uis
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.api.nvim_list_uis = function()
    return { {} }
  end

  local function status()
    return workspace.status()
  end
  local function exec(event)
    vim.api.nvim_exec_autocmds(event, { group = 'WorkspaceTools' })
  end
  -- QuitPre and VimLeavePre coalesce saves within half a second. Tests need a
  -- later quit attempt to exercise a new save.
  local function next_attempt()
    vim.wait(600)
  end

  workspace.setup({ directory = temp .. '/state', auto_save = true, auto_restore = false })
  vim.cmd.edit(vim.fn.fnameescape(project .. '/one.txt'))
  local id = store.id(project, '')

  -- QuitPre records the layout before :qa checks modified buffers.
  exec('QuitPre')
  local entry = assert(store.read(id))
  assert(vim.deep_equal(entry.files, { project .. '/one.txt' }), vim.inspect(entry.files))
  assert(status().last_skip_reason == nil, status().last_skip_reason)
  assert(status().last_error == nil, status().last_error)

  -- The VimLeavePre fallback does not save the same quit twice.
  local updated = entry.updated_at
  exec('VimLeavePre')
  assert(store.read(id).updated_at == updated, 'exit save was repeated for one quit')

  -- Closing one of several ordinary windows is not an exit.
  next_attempt()
  vim.cmd('split ' .. vim.fn.fnameescape(project .. '/two.txt'))
  local split_updated = store.read(id).updated_at
  exec('QuitPre')
  assert(store.read(id).updated_at == split_updated, 'split close replaced the workspace')
  vim.cmd('only')

  -- Skips are retained with a machine-readable reason.
  next_attempt()
  workspace.stop()
  exec('VimLeavePre')
  assert(status().last_skip_reason == 'stopped', status().last_skip_reason)
  assert(store.read_diagnostic() == nil, 'an expected skip must not be persisted')
  workspace.start()

  next_attempt()
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.api.nvim_list_uis = function()
    return {}
  end
  exec('VimLeavePre')
  assert(status().last_skip_reason == 'no_ui', status().last_skip_reason)
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.api.nvim_list_uis = function()
    return { {} }
  end

  next_attempt()
  workspace.setup({ directory = temp .. '/state', auto_save = true, suppressed_dirs = { project } })
  exec('VimLeavePre')
  assert(status().last_skip_reason == 'suppressed_directory', status().last_skip_reason)
  workspace.setup({ directory = temp .. '/state', auto_save = true })

  next_attempt()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].buflisted then
      vim.bo[buf].buflisted = false
    end
  end
  exec('VimLeavePre')
  assert(status().last_skip_reason == 'no_files', status().last_skip_reason)

  -- A provider can cancel without writing, and the cancellation is visible.
  next_attempt()
  vim.cmd.edit(vim.fn.fnameescape(project .. '/one.txt'))
  local cancelling = workspace.register_session_provider({
    name = 'exit-save-cancel',
    before_save = function(ctx)
      if ctx.reason == 'exit_save' then
        ctx.cancelled = true
      end
    end,
  })
  exec('VimLeavePre')
  assert(status().last_skip_reason == 'cancelled', status().last_skip_reason)
  assert(store.read_diagnostic().reason == 'cancelled', 'a cancelled save must be persisted')
  cancelling:remove()

  -- A capture failure is retained and notified; a successful manual save clears it.
  next_attempt()
  workspace.setup({ directory = temp .. '/state', auto_save = true, sessionoptions = 'invalid' })
  local before_notifications = #notifications
  exec('VimLeavePre')
  assert(status().last_error and status().last_error ~= '', 'capture failure was not retained')
  assert(#notifications == before_notifications + 1, 'capture failure was not notified')
  local diagnostic = assert(store.read_diagnostic())
  assert(diagnostic.error == status().last_error, vim.inspect(diagnostic))
  workspace.setup({ directory = temp .. '/state', auto_save = true })
  assert(workspace.save())
  assert(status().last_error == nil, status().last_error)
  assert(store.read_diagnostic() == nil, 'successful save did not clear the persisted diagnostic')

  -- Health reports stopped automatic operations and the last skipped save.
  local records = {}
  local original_health = vim.health
  -- The stub mirrors the real `vim.health` signatures so the plugin keeps type-checking.
  vim.health = {
    start = function(_) end,
    ok = function(message)
      records[#records + 1] = { level = 'ok', message = message }
    end,
    info = function(message)
      records[#records + 1] = { level = 'info', message = message }
    end,
    warn = function(message, ...)
      records[#records + 1] = { level = 'warn', message = message }
    end,
    error = function(message, ...)
      records[#records + 1] = { level = 'error', message = message }
    end,
  }
  workspace.stop()
  health.check()
  local stopped = false
  for _, record in ipairs(records) do
    if record.level == 'warn' and record.message:find('paused after a workspace was deleted or stopped', 1, true) then
      stopped = true
    end
  end
  assert(stopped, 'health did not report stopped automatic saving')
  workspace.start()

  next_attempt()
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.api.nvim_list_uis = function()
    return {}
  end
  exec('VimLeavePre')
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.api.nvim_list_uis = function()
    return { {} }
  end
  records = {}
  health.check()
  local skipped = false
  for _, record in ipairs(records) do
    if record.level == 'info' and record.message:find('last automatic save was skipped', 1, true) then
      skipped = true
    end
  end
  assert(skipped, 'health did not report the last skipped save')

  -- A diagnostic from an earlier process is still visible on the next start.
  store.write_diagnostic({ time = os.time(), reason = 'file_arguments' })
  records = {}
  health.check()
  local persisted = false
  for _, record in ipairs(records) do
    if record.level == 'info' and record.message:find('last recorded automatic save was skipped', 1, true) then
      persisted = true
    end
  end
  assert(persisted, 'health did not report the persisted diagnostic')
  store.clear_diagnostic()
  vim.health = original_health

  -- Exit saves resolve cwd after before_save providers and recheck suppression.
  local destination = temp .. '/provider-project'
  local suppressed = temp .. '/suppressed-project'
  vim.fn.mkdir(destination, 'p')
  vim.fn.mkdir(suppressed, 'p')
  local return_to
  local exit_provider = workspace.register_session_provider({
    name = 'exit-save-cwd',
    before_save = function(ctx)
      if ctx.reason == 'exit_save' then
        vim.api.nvim_set_current_dir(return_to)
      end
    end,
  })
  local reasons = {}
  workspace.setup({
    directory = temp .. '/state',
    auto_save = true,
    suppressed_dirs = { suppressed },
    hooks = {
      pre_save = {
        function(_, ctx)
          reasons[#reasons + 1] = ctx.reason
        end,
      },
    },
  })
  local manual = assert(workspace.save())
  assert(reasons[1] == 'manual_save' and manual.cwd == project)
  return_to = destination
  next_attempt()
  exec('VimLeavePre')
  assert(reasons[2] == 'exit_save')
  assert(status().active.cwd == destination, 'exit save should use the provider-selected cwd')
  assert(store.read(store.id(destination, '')))

  vim.api.nvim_set_current_dir(project)
  return_to = suppressed
  local notification_count = #notifications
  next_attempt()
  exec('VimLeavePre')
  assert(#reasons == 2, 'suppressed exit save should skip pre_save')
  assert(not store.read(store.id(suppressed, '')), 'exit save must respect the selected cwd suppression')
  assert(status().last_skip_reason == 'suppressed_directory', 'exit skip reason not retained')
  assert(#notifications == notification_count)
  exit_provider:remove()

  notify.send = send
  vim.api.nvim_list_uis = list_uis
  workspace.dispose()
end)

test.run()

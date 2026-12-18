local test = require('base_tools.test')

test.it('orders session providers and tears down cancelled or failed saves', function(t)
  local root = vim.fn.getcwd()
  vim.opt.rtp:prepend(root)
  local workspace = require('workspace_tools')
  local store = require('workspace_tools.store')
  local temp = store.normalize(assert(vim.env.WORKSPACE_TEST_DIR))
  local project = temp .. '/project'
  vim.fn.mkdir(project, 'p')
  vim.fn.writefile({ 'one' }, project .. '/one.txt')
  vim.fn.writefile({ 'two' }, project .. '/two.txt')
  vim.api.nvim_set_current_dir(project)
  workspace.setup({ directory = temp .. '/state', auto_save = false })

  local function same(actual, expected, label)
    test.eq(expected, actual, label)
  end

  local events = {}
  local function record(event)
    events[#events + 1] = event
  end

  local function provider(name, priority)
    return {
      name = name,
      priority = priority,
      before_save = function(ctx)
        record(name .. ':before_save')
        assert(ctx.reason == 'manual_save')
        return name
      end,
      after_save = function(_, state)
        record(name .. ':after_save')
        assert(state == name)
      end,
      before_capture = function(ctx)
        record(name .. ':before_capture')
        assert(ctx.entry and ctx.entry.cwd == project)
        assert(ctx.sidecar and ctx.sidecar('probe'):match('%.probe%.json$'))
        return name
      end,
      after_capture = function(_, state)
        record(name .. ':after_capture')
        assert(state == name)
      end,
      before_restore = function(ctx)
        record(name .. ':before_restore')
        assert(ctx.reason == 'manual_restore' and ctx.entry and ctx.entry.cwd == project)
        return name
      end,
      after_restore = function(_, state)
        record(name .. ':after_restore')
        assert(state == name)
      end,
    }
  end

  local sidecar_path
  local sidecar_probe = workspace.register_session_provider({
    name = 'sidecar-probe',
    before_capture = function(ctx)
      sidecar_path = ctx.sidecar('probe')
      local file = assert(io.open(sidecar_path, 'w'))
      file:write('sidecar')
      file:close()
    end,
  })
  local first = workspace.register_session_provider(provider('first'))
  local second = workspace.register_session_provider(provider('second'))
  local saved = assert(workspace.save())
  assert(sidecar_path and vim.fn.filereadable(sidecar_path) == 1, 'provider sidecar was not writable')
  sidecar_probe:remove()
  vim.fn.delete(sidecar_path)
  same(events, {
    'first:before_save',
    'second:before_save',
    'first:before_capture',
    'second:before_capture',
    'second:after_capture',
    'first:after_capture',
    'second:after_save',
    'first:after_save',
  }, 'save lifecycle order')

  events = {}
  assert(workspace.restore(saved))
  same(events, {
    'first:before_restore',
    'second:before_restore',
    'second:after_restore',
    'first:after_restore',
  }, 'restore lifecycle order')
  first:remove()
  second:remove()

  -- Priorities reorder before callbacks and reverse after callbacks.
  events = {}
  local late = workspace.register_session_provider({
    name = 'late',
    priority = 10,
    before_capture = function()
      record('late:before')
    end,
    after_capture = function()
      record('late:after')
    end,
  })
  local early = workspace.register_session_provider({
    name = 'early',
    priority = -10,
    before_capture = function()
      record('early:before')
    end,
    after_capture = function()
      record('early:after')
    end,
  })
  assert(workspace.save())
  same(events, { 'early:before', 'late:before', 'late:after', 'early:after' }, 'provider priority order')
  late:remove()
  early:remove()

  -- Provider-owned buffers bypass both the modified guard and old-buffer cleanup.
  vim.fn.writefile({ 'owned' }, project .. '/owned.txt')
  vim.cmd.edit(vim.fn.fnameescape(project .. '/owned.txt'))
  local owned = vim.api.nvim_get_current_buf()
  vim.bo[owned].buflisted = false
  vim.cmd.edit(vim.fn.fnameescape(project .. '/one.txt'))
  vim.api.nvim_buf_set_lines(owned, 0, -1, false, { 'unsaved plugin state' })
  assert(vim.bo[owned].modified)
  local owner = workspace.register_session_provider({
    name = 'owner',
    owns_buffer = function(buf)
      return buf == owned
    end,
  })
  assert(workspace.restore(saved))
  assert(vim.api.nvim_buf_is_valid(owned), 'owned buffer must survive old-buffer cleanup')
  assert(vim.api.nvim_buf_get_lines(owned, 0, -1, false)[1] == 'unsaved plugin state')
  vim.api.nvim_buf_delete(owned, { force = true })
  owner:remove()

  -- before_save may cancel the operation without writing a bundle.
  events = {}
  local cancelling = workspace.register_session_provider({
    name = 'cancelling',
    before_save = function(ctx)
      ctx.cancelled = true
      record('cancelling:before_save')
      return 'cancelled'
    end,
    after_save = function(ctx, state)
      record('cancelling:after_save')
      assert(ctx.cancelled and state == 'cancelled')
      assert(ctx.error == nil)
    end,
  })
  local cancelled, cancel_err = workspace.save({ name = 'cancelled' })
  assert(not cancelled and not cancel_err, 'provider cancellation must skip without an error')
  assert(not store.read(store.id(project, 'cancelled')), 'cancelled save must not write a bundle')
  same(events, { 'cancelling:before_save', 'cancelling:after_save' }, 'cancelled save teardown')
  cancelling:remove()

  -- A cancelled save is reported once, at INFO level, without writing a bundle.
  local notify = t:stub(vim, 'notify')
  local command_cancelling = workspace.register_session_provider({
    name = 'command-cancelling',
    before_save = function(ctx)
      ctx.cancelled = true
    end,
  })
  vim.cmd('WorkspaceTools save command cancelled')
  notify:restore()
  command_cancelling:remove()
  assert(notify:count() == 1, 'a cancelled save must report once')
  assert(notify.calls[1][2] == vim.log.levels.INFO, 'a cancelled save must not be reported as an error')
  assert(notify.calls[1][1]:find('cancelled', 1, true), notify.calls[1][1])
  assert(not store.read(store.id(project, 'command cancelled')), 'a cancelled command must not write a bundle')

  -- A failed before callback still tears down providers that were already prepared.
  events = {}
  local probe = workspace.register_session_provider({
    name = 'probe',
    before_save = function()
      record('probe:before_save')
      return 'save'
    end,
    before_capture = function()
      record('probe:before_capture')
      return 'prepared'
    end,
    after_capture = function(ctx, state)
      record('probe:after_capture')
      assert(state == 'prepared')
      assert(ctx.error and ctx.error:find('boom', 1, true), 'after_capture must receive the primary failure')
    end,
    after_save = function(ctx, state)
      record('probe:after_save')
      assert(state == 'save')
      assert(ctx.error and ctx.error:find('boom', 1, true), 'after_save must receive the primary failure')
    end,
  })
  local failing = workspace.register_session_provider({
    name = 'failing',
    priority = 10,
    before_capture = function()
      error('boom')
    end,
    after_capture = function()
      error('failing after_capture must not run')
    end,
  })
  local entry, err = workspace.save()
  assert(not entry and err and err:find('boom', 1, true), 'provider failure must surface')
  same(
    events,
    { 'probe:before_save', 'probe:before_capture', 'probe:after_capture', 'probe:after_save' },
    'failed save teardown'
  )
  probe:remove()
  failing:remove()

  -- after_restore runs when sourcing the saved session fails.
  local broken_id = store.id(project, 'broken provider record')
  store.write({
    version = 1,
    id = broken_id,
    cwd = project,
    name = 'broken provider record',
    created_at = 1,
    updated_at = 1,
    accessed_at = 1,
    files = {},
    session = 'this is invalid vimscript\n',
  })
  local restored_state
  local restore_probe = workspace.register_session_provider({
    name = 'restore-probe',
    before_restore = function(ctx)
      assert(ctx.entry and ctx.entry.id == broken_id)
      return { phase = 'restore' }
    end,
    after_restore = function(ctx, state)
      restored_state = { state = state, error = ctx.error }
    end,
  })
  entry, err = workspace.restore({ id = broken_id })
  assert(not entry and err, 'broken session must fail')
  assert(restored_state and restored_state.state.phase == 'restore' and restored_state.error, 'after_restore must run')
  restore_probe:remove()

  -- A failing cleanup step must not turn a restored session into a failed restore.
  vim.api.nvim_set_current_dir(project)
  vim.cmd('split ' .. vim.fn.fnameescape(project .. '/stale.txt'))
  local stale = vim.api.nvim_get_current_buf()
  vim.cmd('close')
  assert(vim.api.nvim_buf_is_valid(stale) and #vim.fn.win_findbuf(stale) == 0, 'stale buffer must stay hidden')
  local exploding = workspace.register_session_provider({
    name = 'exploding-owns-buffer',
    owns_buffer = function()
      error('owns_buffer exploded')
    end,
  })
  local cleaned, cleanup_error = workspace.restore(saved)
  exploding:remove()
  assert(cleaned, cleanup_error)
  assert(not workspace.status().blocked, 'a cleanup failure must not block automatic saving')
  assert(vim.api.nvim_buf_is_valid(stale), 'a failed cleanup step must leave its buffer alone')

  -- Duplicate provider names and malformed callbacks are rejected.
  local duplicate = workspace.register_session_provider({ name = 'duplicate' })
  local ok = pcall(workspace.register_session_provider, { name = 'duplicate' })
  assert(not ok, 'duplicate provider names must be rejected')
  duplicate:remove()
  ---@diagnostic disable-next-line: assign-type-mismatch
  ok = pcall(workspace.register_session_provider, { name = 'invalid', before_capture = true })
  assert(not ok, 'non-function callbacks must be rejected')

  -- Successful operations emit User events with entry metadata and reason.
  local event_dir = temp .. '/events'
  vim.fn.mkdir(event_dir, 'p')
  vim.fn.writefile({ 'event' }, event_dir .. '/event.txt')
  vim.api.nvim_set_current_dir(event_dir)
  vim.cmd.edit(vim.fn.fnameescape(event_dir .. '/event.txt'))
  local seen, handles = {}, {}
  for _, name in ipairs({ 'Saved', 'Restored', 'Deleted' }) do
    handles[#handles + 1] = vim.api.nvim_create_autocmd('User', {
      pattern = 'WorkspaceTools' .. name,
      callback = function(ev)
        seen[name] = ev.data
      end,
    })
  end
  local event_entry = assert(workspace.save({ name = 'events' }))
  assert(seen.Saved and seen.Saved.entry.id == event_entry.id and seen.Saved.reason == 'manual_save')
  assert(workspace.restore(event_entry))
  assert(seen.Restored and seen.Restored.entry.id == event_entry.id and seen.Restored.reason == 'manual_restore')
  assert(workspace.delete(event_entry))
  assert(seen.Deleted and seen.Deleted.entry.id == event_entry.id and seen.Deleted.reason == 'manual_delete')
  for _, handle in ipairs(handles) do
    vim.api.nvim_del_autocmd(handle)
  end

  -- Setup announces readiness for a first or changed configuration only.
  local ready = 0
  local ready_autocmd = vim.api.nvim_create_autocmd('User', {
    pattern = 'WorkspaceToolsReady',
    callback = function()
      ready = ready + 1
    end,
  })
  workspace.setup({ directory = temp .. '/state', auto_save = false })
  assert(ready == 0, 'an unchanged setup must not announce readiness again')
  workspace.setup({ directory = temp .. '/state', auto_save = false, suppressed_dirs = {} })
  assert(ready == 1, 'a changed setup must announce readiness')
  vim.api.nvim_del_autocmd(ready_autocmd)
end)

test.run()

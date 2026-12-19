local test = require('base_tools.test')
local helpers = dofile('tests/helpers.lua')
local workspace = require('workspace_tools')
local store = require('workspace_tools.store')
local project, events

test.before_each(function(t)
  project = helpers.workspace(t).cwd
  helpers.edit('one.txt')
  events = {}
end)

local function record(event)
  events[#events + 1] = event
end

local function provider(name)
  local spec = { name = name }
  for _, phase in ipairs({ 'save', 'capture', 'restore' }) do
    spec['before_' .. phase] = function(ctx)
      record(name .. ':before_' .. phase)
      if phase ~= 'capture' then
        test.eq('manual_' .. phase, ctx.reason)
      end
      if phase ~= 'save' then
        test.eq(project, ctx.entry.cwd)
      end
      if phase == 'capture' then
        test.matches(ctx.sidecar('probe'), '%.probe%.json$')
      end
      return name
    end
    spec['after_' .. phase] = function(_, state)
      test.eq(name, state)
      record(name .. ':after_' .. phase)
    end
  end
  return spec
end

test.it('retains providers across disposal until their owner removes them', function(t)
  local directory = require('workspace_tools.config'):get('directory')
  local handle = workspace.register_session_provider({
    name = 'retained',
    before_save = function()
      record('save')
    end,
  })
  t:defer(function()
    handle:remove()
  end)

  workspace.dispose()
  workspace.setup({ directory = directory, auto_save = false })
  assert(workspace.save())
  test.eq({ 'save' }, events)

  handle:remove()
  assert(workspace.save())
  test.eq({ 'save' }, events)
end)

test.it('provides writable sidecar paths', function(t)
  local sidecar_path
  helpers.provider(t, {
    name = 'sidecar-probe',
    before_capture = function(ctx)
      sidecar_path = ctx.sidecar('probe')
      local file = assert(io.open(sidecar_path, 'w'))
      file:write('sidecar')
      file:close()
    end,
  })
  assert(workspace.save())
  assert(sidecar_path and vim.fn.filereadable(sidecar_path) == 1, 'provider sidecar was not writable')
end)

test.it('unwinds save, capture and restore in reverse order', function(t)
  helpers.provider(t, provider('first'))
  helpers.provider(t, provider('second'))
  local saved = assert(workspace.save())
  test.eq({
    'first:before_save',
    'second:before_save',
    'first:before_capture',
    'second:before_capture',
    'second:after_capture',
    'first:after_capture',
    'second:after_save',
    'first:after_save',
  }, events, 'save lifecycle order')

  events = {}
  assert(workspace.restore(saved))
  test.eq({
    'first:before_restore',
    'second:before_restore',
    'second:after_restore',
    'first:after_restore',
  }, events, 'restore lifecycle order')
end)

test.it('applies priority before registration order', function(t)
  for _, name in ipairs({ 'late', 'early' }) do
    helpers.provider(t, {
      name = name,
      priority = name == 'early' and -10 or 10,
      before_capture = function()
        record(name .. ':before')
      end,
      after_capture = function()
        record(name .. ':after')
      end,
    })
  end
  assert(workspace.save())
  test.eq({ 'early:before', 'late:before', 'late:after', 'early:after' }, events, 'provider priority order')
end)

test.it('preserves modified provider buffers during restore', function(t)
  local saved = assert(workspace.save())
  vim.fn.writefile({ 'owned' }, project .. '/owned.txt')
  vim.cmd.edit(vim.fn.fnameescape(project .. '/owned.txt'))
  local owned = vim.api.nvim_get_current_buf()
  vim.bo[owned].buflisted = false
  vim.cmd.edit(vim.fn.fnameescape(project .. '/one.txt'))
  vim.api.nvim_buf_set_lines(owned, 0, -1, false, { 'unsaved plugin state' })
  assert(vim.bo[owned].modified)
  helpers.provider(t, {
    name = 'owner',
    owns_buffer = function(buf)
      return buf == owned
    end,
  })
  assert(workspace.restore(saved))
  assert(vim.api.nvim_buf_is_valid(owned), 'owned buffer must survive old-buffer cleanup')
  assert(vim.api.nvim_buf_get_lines(owned, 0, -1, false)[1] == 'unsaved plugin state')
end)

test.it('unwinds cancelled saves without writing', function(t)
  helpers.provider(t, {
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
  test.eq({ 'cancelling:before_save', 'cancelling:after_save' }, events, 'cancelled save teardown')
end)

test.it('notifies once on command cancellation', function(t)
  local notify = t:stub(vim, 'notify')
  helpers.provider(t, {
    name = 'command-cancelling',
    before_save = function(ctx)
      ctx.cancelled = true
    end,
  })
  vim.cmd('WorkspaceTools save command cancelled')
  assert(notify:count() == 1, 'a cancelled save must report once')
  assert(notify.calls[1][2] == vim.log.levels.INFO, 'a cancelled save must not be reported as an error')
  assert(notify.calls[1][1]:find('cancelled', 1, true), notify.calls[1][1])
  assert(not store.read(store.id(project, 'command cancelled')), 'a cancelled command must not write a bundle')
end)

test.it('unwinds only prepared providers after capture fails', function(t)
  helpers.provider(t, {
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
  helpers.provider(t, {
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
  test.eq(
    { 'probe:before_save', 'probe:before_capture', 'probe:after_capture', 'probe:after_save' },
    events,
    'failed save teardown'
  )
end)

test.it('runs after_restore when sourcing fails', function(t)
  local saved = assert(workspace.save())
  local broken = assert(store.read(saved.id))
  broken.session = 'this is invalid vimscript'
  store.write(broken)
  local restored_state
  helpers.provider(t, {
    name = 'restore-probe',
    before_restore = function(ctx)
      assert(ctx.entry and ctx.entry.id == broken.id)
      return { phase = 'restore' }
    end,
    after_restore = function(ctx, state)
      restored_state = { state = state, error = ctx.error }
    end,
  })
  local entry, err = workspace.restore({ id = broken.id })
  assert(not entry and err, 'broken session must fail')
  assert(restored_state and restored_state.state.phase == 'restore' and restored_state.error, 'after_restore must run')
end)

test.it('keeps a successful restore after cleanup fails', function(t)
  local saved = assert(workspace.save())
  vim.cmd('split ' .. vim.fn.fnameescape(project .. '/stale.txt'))
  local stale = vim.api.nvim_get_current_buf()
  vim.cmd('close')
  assert(vim.api.nvim_buf_is_valid(stale) and #vim.fn.win_findbuf(stale) == 0, 'stale buffer must stay hidden')
  helpers.provider(t, {
    name = 'exploding-owns-buffer',
    owns_buffer = function()
      error('owns_buffer exploded')
    end,
  })
  local cleaned, cleanup_error = workspace.restore(saved)
  assert(cleaned, cleanup_error)
  assert(not workspace.status().blocked, 'a cleanup failure must not block automatic saving')
  assert(vim.api.nvim_buf_is_valid(stale), 'a failed cleanup step must leave its buffer alone')
end)

test.it('rejects duplicate names and invalid callbacks', function(t)
  helpers.provider(t, { name = 'duplicate' })
  local ok = pcall(workspace.register_session_provider, { name = 'duplicate' })
  assert(not ok, 'duplicate provider names must be rejected')
  ---@diagnostic disable-next-line: assign-type-mismatch
  ok = pcall(workspace.register_session_provider, { name = 'invalid', before_capture = true })
  assert(not ok, 'non-function callbacks must be rejected')
end)

test.it('emits metadata and reasons for successful operations', function(t)
  local seen = {}
  for _, name in ipairs({ 'Saved', 'Restored', 'Deleted' }) do
    local id = vim.api.nvim_create_autocmd('User', {
      pattern = 'WorkspaceTools' .. name,
      callback = function(ev)
        seen[name] = ev.data
      end,
    })
    t:defer(function()
      vim.api.nvim_del_autocmd(id)
    end)
  end
  local event_entry = assert(workspace.save({ name = 'events' }))
  assert(seen.Saved and seen.Saved.entry.id == event_entry.id and seen.Saved.reason == 'manual_save')
  assert(workspace.restore(event_entry))
  assert(seen.Restored and seen.Restored.entry.id == event_entry.id and seen.Restored.reason == 'manual_restore')
  assert(workspace.delete(event_entry))
  assert(seen.Deleted and seen.Deleted.entry.id == event_entry.id and seen.Deleted.reason == 'manual_delete')
end)

test.run()

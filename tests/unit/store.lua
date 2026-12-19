local test = require('base_tools.test')
local helpers = dofile('tests/helpers.lua')
local workspace = require('workspace_tools')
local store = require('workspace_tools.store')
local file = require('base_tools.file')

test.before_each(function(t)
  helpers.workspace(t)
  helpers.edit('one.txt')
end)

test.it('removes only abandoned workspace temporaries', function(t)
  store.prepare()
  local job = vim.fn.jobstart({ 'sh', '-c', 'exit 0' })
  local dead_pid = vim.fn.jobpid(job)
  vim.fn.jobwait({ job })
  local stale = store.directory() .. '/.tmp-' .. dead_pid .. '-1.vim'
  local live = store.directory() .. '/.tmp-' .. vim.fn.getpid() .. '-1.vim'
  vim.fn.writefile({ '' }, stale)
  vim.fn.writefile({ '' }, live)
  local tag = '.tmp-' .. dead_pid .. '-1'
  local target = store.path(string.rep('f', 64))
  local unrelated = store.directory() .. '/unrelated.json' .. tag
  for _, path in ipairs({
    target .. tag,
    store.diagnostic_path() .. tag,
    store.sidecar(string.rep('f', 64), 'tasks') .. tag,
    unrelated,
  }) do
    vim.fn.writefile({ '' }, path)
  end
  local kill = t:stub(vim.uv, 'kill', function()
    return nil, 'permission denied', 'EPERM'
  end)
  local removed = store.clean_temporaries()
  kill:restore()
  assert(removed == 0, 'inconclusive probes must preserve temporary files')
  assert(store.clean_temporaries() == 4, 'a stale temporary file was not removed')
  assert(vim.fn.filereadable(stale) == 0, 'a stale temporary file survived')
  assert(vim.fn.filereadable(live) == 1, 'a live temporary file was removed')
  assert(vim.fn.filereadable(unrelated) == 1)
end)

test.it('preserves another writer script on exclusive create failure', function(t)
  store.prepare()
  local collision = store.directory() .. '/existing.vim'
  assert(file.write_exclusive(collision, 'preserve'))
  t:stub(file, 'temporary_path', function()
    return collision
  end)
  assert(not pcall(require('workspace_tools.session').capture, { reason = 'manual_save' }))
  test.eq('preserve', file.read_all(collision))
end)

test.it('keeps the previous bundle on disk full', function(t)
  local saved = assert(workspace.save())
  local current = assert(store.read(saved.id))
  current.updated_at = current.updated_at + 1
  t:stub(file, 'write_atomic', function()
    return nil, 'disk full', 'ENOSPC'
  end)
  test.raises('disk full', function()
    store.write(current)
  end)
  test.eq(saved.updated_at, store.read(saved.id).updated_at)
end)

test.it('preserves session data when rename fails', function(t)
  local saved = assert(workspace.save())
  local original = store.read(saved.id).session
  t:stub(vim.uv, 'fs_rename', function()
    return nil, 'simulated rename failure'
  end)
  local entry, err = workspace.save()
  assert(not entry and err and err:find('simulated rename failure', 1, true))
  assert(store.read(saved.id).session == original)
end)

test.it('lists valid records beside corrupt and unsupported bundles', function()
  local saved = assert(workspace.save())
  local future = assert(store.read(saved.id))
  future.id = string.rep('b', 64)
  future.version = 2
  local bad_id = string.rep('a', 64)
  assert(file.write_exclusive(store.path(bad_id), '{broken'))
  local list, errors = workspace.list()
  assert(#list == 1 and #errors == 1)

  assert(file.write_json_atomic(store.path(future.id), future))
  list, errors = workspace.list()
  assert(#list == 1 and #errors == 2, vim.inspect(errors))
  local unsupported = false
  for _, err in ipairs(errors) do
    unsupported = unsupported or err:find('unsupported workspace bundle version 2', 1, true) ~= nil
  end
  assert(unsupported, vim.inspect(errors))
  assert(workspace.restore(saved))
end)

test.it('deletes only sidecars of the selected workspace', function()
  local saved = assert(workspace.save())
  local named = assert(workspace.save({ name = 'named' }))
  local sidecar, other_sidecar = store.sidecar(named.id, 'tasks'), store.sidecar(saved.id, 'tasks')
  vim.fn.writefile({ '{}' }, sidecar)
  vim.fn.writefile({ '{}' }, other_sidecar)
  assert(workspace.delete(named.id))
  assert(not store.read(named.id))
  assert(vim.fn.filereadable(sidecar) == 0, 'delete left a sidecar behind')
  assert(vim.fn.filereadable(other_sidecar) == 1, 'delete removed another workspace sidecar')
  assert(#vim.fn.glob(store.directory() .. '/.tmp-*', false, true) == 0, 'temporary file leaked')
  assert(#vim.fn.glob(store.directory() .. '/*.json.tmp-*', false, true) == 0, 'temporary file leaked')
end)

test.run()

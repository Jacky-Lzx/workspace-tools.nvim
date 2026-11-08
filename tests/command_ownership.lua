vim.opt.rtp:prepend(vim.fn.getcwd())
local registry = require('workspace_tools.user_command')
local function exercise(buffer, batch)
  local function create(name, callback, opts)
    if batch then
      return registry.create_many({
        { 'BatchCompanionFixture', function() end },
        { name, callback, opts },
      }, buffer)[2]
    end
    return registry.create(name, callback, opts, buffer)
  end
  local function command()
    return (buffer and vim.api.nvim_buf_get_commands(buffer, {}) or vim.api.nvim_get_commands({})).OwnedCommandFixture
  end
  local calls = 0
  local stale = create('OwnedCommandFixture', function(args)
    assert(args.bang and args.args == 'two words')
    calls = calls + 1
  end, { nargs = '?', bang = true, desc = 'same description' })
  vim.cmd('OwnedCommandFixture! two words')
  assert(calls == 1)
  local cleanup = create('OwnedCommandFixture', function()
    calls = calls + 10
  end, { desc = 'same description' })
  stale()
  vim.cmd('OwnedCommandFixture')
  assert(calls == 11)
  local native_create = vim.api.nvim_create_user_command
  if buffer then
    native_create = function(...)
      vim.api.nvim_buf_create_user_command(buffer, ...)
    end
  end
  native_create('OwnedCommandFixture', function() end, { desc = 'same description' })
  local user = command()
  local ok, err = pcall(create, 'OwnedCommandFixture', function() end, { force = true })
  assert(not ok and tostring(err):find('Command already exists', 1, true))
  cleanup()
  registry.delete('OwnedCommandFixture', buffer)
  assert(vim.deep_equal(user, command()))
  if buffer then
    vim.api.nvim_buf_del_user_command(buffer, 'OwnedCommandFixture')
  else
    vim.api.nvim_del_user_command('OwnedCommandFixture')
  end
  registry.delete('BatchCompanionFixture', buffer)
end
exercise(nil)
exercise(vim.api.nvim_get_current_buf())
exercise(nil, true)
exercise(vim.api.nvim_get_current_buf(), true)

local function batch_checks(buffer)
  local get = buffer and 'nvim_buf_get_commands' or 'nvim_get_commands'
  local original, scans = vim.api[get], 0
  vim.api[get] = function(...)
    scans = scans + 1
    return original(...)
  end
  local commands = {}
  for i = 1, 7 do
    commands[i] = { 'BatchCountFixture' .. i, function() end }
  end
  local cleanups = registry.create_many(commands, buffer)
  assert(scans == 2, 'Batch registration must use two snapshots regardless of command count')
  vim.api[get] = original
  for _, cleanup in ipairs(cleanups) do
    cleanup()
  end

  -- A conflict late in the batch must be detected before installing any command.
  local create = buffer
      and function(name, callback, opts)
        vim.api.nvim_buf_create_user_command(buffer, name, callback, opts)
      end
    or vim.api.nvim_create_user_command
  create('BatchConflictFixture', function() end, {})
  local ok, err = pcall(registry.create_many, {
    { 'BatchFirstFixture', function() end },
    { 'BatchConflictFixture', function() end, { force = true } },
  }, buffer)
  assert(not ok and tostring(err):find('Command already exists', 1, true))
  local snapshot = buffer and original(buffer, {}) or original({})
  assert(not snapshot.BatchFirstFixture and snapshot.BatchConflictFixture)
  if buffer then
    vim.api.nvim_buf_del_user_command(buffer, 'BatchConflictFixture')
  else
    vim.api.nvim_del_user_command('BatchConflictFixture')
  end

  ok, err = pcall(registry.create_many, {
    { 'BatchFirstFixture', function() end },
    { 'BatchFirstFixture', function() end },
  }, buffer)
  assert(not ok and tostring(err):find('Duplicate command', 1, true))
  snapshot = buffer and original(buffer, {}) or original({})
  assert(not snapshot.BatchFirstFixture)

  -- Native validation may fail after an earlier command was successfully replaced.
  local stale = registry.create('BatchFirstFixture', function() end, nil, buffer)
  ok = pcall(registry.create_many, {
    { 'BatchFirstFixture', function() end },
    { 'BatchInvalidFixture', function() end, { nargs = 'invalid' } },
  }, buffer)
  assert(not ok)
  stale()
  snapshot = buffer and original(buffer, {}) or original({})
  assert(snapshot.BatchFirstFixture and not snapshot.BatchInvalidFixture)
  registry.delete('BatchFirstFixture', buffer)
  snapshot = buffer and original(buffer, {}) or original({})
  assert(not snapshot.BatchFirstFixture, 'Partial batch lost ownership of its installed command')
end
batch_checks(nil)
batch_checks(vim.api.nvim_get_current_buf())

local buffer = vim.api.nvim_create_buf(false, true)
local cleanups = registry.create_many({ { 'BatchWipeFixture', function() end } }, buffer)
vim.api.nvim_buf_delete(buffer, { force = true })
cleanups[1]()

-- Native startup entry points must stay cold and share the main batch snapshots.
local original, scans = vim.api.nvim_get_commands, 0
vim.api.nvim_get_commands = function(...)
  scans = scans + 1
  return original(...)
end
dofile('plugin/workspace-tools.lua')
dofile('plugin/workspace_tools-info.lua')
assert(scans == 4, 'Workspace startup must enumerate global commands only four times')
vim.api.nvim_get_commands = original
assert(not package.loaded.workspace_tools, 'Registering commands must not initialize workspaces')
print('Command ownership: single/batched scopes, reload, conflicts, partial failure, cleanup and cold startup passed')

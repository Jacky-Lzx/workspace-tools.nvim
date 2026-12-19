local version, dependency_error = require('workspace_tools.requirements').check()
assert(version, 'workspace-tools.nvim: ' .. (dependency_error or ''))

---@class workspace_tools.Plugin
local M = { version = require('workspace_tools.version') }

local config = require('workspace_tools.config')
local store = require('workspace_tools.store')
local session = require('workspace_tools.session')
local session_providers = require('workspace_tools.session.providers')
local notify = require('workspace_tools.notify')
local lifecycle = require('workspace_tools.lifecycle')

local unregister_commands
local state = {
  initialized = false,
  configured = false,
  released = false,
  busy = false,
  blocked = false,
  stopped = false,
  active = nil,
  explicit = false,
  last_skip_reason = nil,
  last_error = nil,
  last_exit_save_at = nil,
}

---@alias workspace_tools.OperationReason
---| 'manual_save'
---| 'exit_save'
---| 'manual_restore'
---| 'auto_restore'
---| 'manual_delete'

---@class workspace_tools.HookContext
---@field reason workspace_tools.OperationReason

local function now()
  local seconds, microseconds = vim.uv.gettimeofday()
  return seconds + microseconds / 1000000
end

---@param event string
---@param entry table
---@param ctx workspace_tools.HookContext
local function hooks(event, entry, ctx)
  for _, callback in ipairs(config:get('hooks', event)) do
    if callback(store.metadata(entry), ctx) == false then
      error(event .. ' hook cancelled operation')
    end
  end
end

local function operation_result(ok, value)
  if ok then
    return value
  end
  if type(value) == 'table' and value.level == vim.log.levels.WARN and type(value.message) == 'string' then
    return nil, value.message, value.level
  end
  return nil, tostring(value)
end

-- Manual operations work before setup, but never resume automation that disable()
-- or dispose() released, and never reset a retained configuration.
local function ensure_configured()
  if state.configured or state.released then
    return
  end
  M.setup()
end

local function operation(callback, restoring)
  ensure_configured()
  if state.busy then
    return nil, 'workspace operation already in progress'
  end

  state.busy = true
  local ok, value = pcall(callback)
  state.busy = false
  if not ok and restoring then
    state.blocked = true
  end

  return operation_result(ok, value)
end

local function current(name)
  local cwd = store.normalize(vim.fn.getcwd())
  if name == nil and state.active and state.active.cwd == cwd then
    name = state.active.name
  end
  name = name or ''
  assert(type(name) == 'string' and not name:find('[\r\n%z]'), 'invalid workspace name')
  return cwd, name
end

local function resolve(target, missing_hint)
  missing_hint = missing_hint
    or '. Use `:WorkspaceTools save` to create one or `:WorkspaceTools search` to choose another.'
  local function found(entry, description)
    if not entry then
      error({
        message = 'No saved workspace ' .. description .. missing_hint,
        level = vim.log.levels.WARN,
      }, 0)
    end
    return entry
  end
  if type(target) == 'table' then
    return found(store.read(target.id), 'with ID ' .. notify.code(target.id))
  end
  -- A target shaped like an ID may still be a workspace name, so it falls back
  -- to a name lookup before it is reported as missing.
  local id_shaped = type(target) == 'string' and #target == 64 and target:match('^[a-f0-9]+$')
  if id_shaped then
    local entry = store.read(target)
    if entry then
      return entry
    end
  end
  local cwd, name = current(target)
  local entry = store.read(store.id(cwd, name))
  if entry then
    return entry
  end
  if id_shaped then
    return found(nil, 'with ID or name ' .. notify.code(target))
  end
  local description = (name ~= '' and ('named ' .. notify.code(name) .. ' ') or '') .. 'for ' .. notify.code(cwd)
  return found(nil, description)
end

---@param ctx workspace_tools.SessionContext
---@param entry table
local function attach(ctx, entry)
  ctx.entry = store.metadata(entry)
  ctx.sidecar = function(name)
    return store.sidecar(entry.id, name)
  end
end

---@param event string
---@param entry table
---@param reason workspace_tools.OperationReason
---@param metadata? table Metadata already built for this entry, such as ctx.entry.
local function announce(event, entry, reason, metadata)
  pcall(vim.api.nvim_exec_autocmds, 'User', {
    pattern = 'WorkspaceTools' .. event,
    data = {
      entry = metadata or store.metadata(entry),
      reason = reason,
      sidecar = function(name)
        return store.sidecar(entry.id, name)
      end,
    },
  })
end

---@param opts? {name?:string}
---@param reason workspace_tools.OperationReason
---@return workspace_tools.Metadata? workspace, string? error, integer? level
local function save(opts, reason)
  return operation(function()
    local ctx = { reason = reason }
    return session_providers.run('save', ctx, function()
      local cwd, name = current(opts and opts.name)
      if reason == 'exit_save' then
        local denied = lifecycle.denied(state, cwd, true)
        if denied then
          ctx.cancelled = true
          state.last_skip_reason = denied
          return nil
        end
      end
      local id, timestamp = store.id(cwd, name), now()
      local entry = store.read(id) or { version = 1, id = id, cwd = cwd, name = name, created_at = timestamp }
      entry.updated_at, entry.accessed_at = timestamp, timestamp
      entry.files = session.files()
      attach(ctx, entry)
      hooks('pre_save', entry, ctx)
      entry.session = session.capture(ctx)
      entry.files = session.files()
      attach(ctx, entry)
      store.write(entry)
      state.active, state.blocked, state.explicit = store.metadata(entry), false, true
      state.last_skip_reason, state.last_error = nil, nil
      pcall(store.clear_diagnostic)
      announce('Saved', entry, reason, ctx.entry)
      hooks('post_save', entry, ctx)
      return store.metadata(entry)
    end)
  end)
end

---Save the effective current directory, or a named workspace within it.
---Provider cancellation returns nil without an error.
---@param opts? {name?:string}
---@return workspace_tools.Metadata? workspace, string? error, integer? level
function M.save(opts)
  return save(opts, 'manual_save')
end

---@param target? workspace_tools.Target
---@param reason workspace_tools.OperationReason
local function restore(target, reason)
  return operation(function()
    local entry = resolve(target)
    assert(vim.fn.isdirectory(entry.cwd) == 1, 'workspace directory no longer exists: ' .. entry.cwd)
    session.check_modified()
    local ctx = { reason = reason }
    attach(ctx, entry)
    hooks('pre_restore', entry, ctx)
    session.restore(entry, ctx)
    entry.accessed_at = now()
    store.write(entry)
    state.active, state.explicit = store.metadata(entry), true
    attach(ctx, entry)
    announce('Restored', entry, reason, ctx.entry)
    hooks('post_restore', entry, ctx)
    state.blocked = false
    if state.last_skip_reason == 'blocked' then
      state.last_skip_reason = nil
    end
    return store.metadata(entry)
  end, true)
end

---Restore by metadata, ID, name in the current directory, or current workspace.
---@param target? workspace_tools.Target
---@return workspace_tools.Metadata? workspace, string? error, integer? level
function M.restore(target)
  return restore(target, 'manual_restore')
end

---Register a plugin that needs to suppress and restore its UI around session capture or restore.
---@param provider workspace_tools.SessionProvider
---@return { remove: fun(self: table) }
function M.register_session_provider(provider)
  return session_providers.register(provider)
end

---List metadata in most-recently-used order; query uses native fuzzy matching.
---@param opts? workspace_tools.ListOptions
---@return workspace_tools.Metadata[] items, string[] errors
function M.list(opts)
  local items, errors = store.list()

  opts = opts or {}
  if opts.query and opts.query ~= '' then
    items = vim.fn.matchfuzzy(items, opts.query, { key = 'search' })
  end
  if opts.limit then
    items = vim.list_slice(items, 1, opts.limit)
  end

  return items, errors
end

---Restore the most recently used workspace.
---@return workspace_tools.Metadata? workspace, string? error, integer? level
function M.last()
  local items = M.list({ limit = 1 })
  if not items[1] then
    return nil, 'No saved workspaces. Use `:WorkspaceTools save` to create one.', vim.log.levels.WARN
  end
  return M.restore(items[1])
end

---Delete the target or the current workspace.
---@param target? workspace_tools.Target
---@return workspace_tools.Metadata? workspace, string? error, integer? level
function M.delete(target)
  return operation(function()
    local entry = resolve(target)
    store.delete(entry.id)
    if state.active and state.active.id == entry.id then
      state.active = nil
      state.stopped = true -- do not recreate a deliberately deleted workspace on exit
    elseif store.normalize(vim.fn.getcwd()) == entry.cwd and entry.name == '' then
      state.stopped = true
    end
    local metadata = store.metadata(entry)
    announce('Deleted', entry, 'manual_delete', metadata)
    -- Listeners and hooks may still read sidecar state before it is removed.
    local notified, hook_error = pcall(hooks, 'post_delete', entry, { reason = 'manual_delete' })
    store.delete_sidecars(entry.id)
    if not notified then
      error(hook_error, 0)
    end
    return vim.deepcopy(metadata)
  end)
end

---Pause automatic saving until start() is called.
function M.stop()
  state.stopped = true
end

---Clear the automatic save pause without enabling disabled handlers.
function M.start()
  state.stopped = false
  if state.last_skip_reason == 'stopped' then
    state.last_skip_reason = nil
  end
end

---Return an independent snapshot of the current lifecycle state.
---@return workspace_tools.Status
function M.status()
  return vim.deepcopy(state)
end

---Open the workspace picker.
---@param opts? workspace_tools.SearchOptions
---@return any handle Backend-specific result, or nil when no picker opens.
function M.search(opts)
  ensure_configured()
  return require('workspace_tools.picker').open(opts or {})
end

---Apply options from fresh defaults and enable automatic handlers.
---@param opts? workspace_tools.Config
---@return workspace_tools.Plugin
function M.setup(opts)
  local previous = state.configured and config:get() or nil
  config:configure(opts, function()
    if not unregister_commands then
      unregister_commands = require('workspace_tools.commands').register(function(target, missing_hint)
        return operation_result(pcall(resolve, target, missing_hint))
      end)
    end
  end)
  -- Lazily loaded integrations register on readiness, so announce it only for a
  -- first configuration or a changed one instead of on every repeated setup.
  local changed = previous == nil or not vim.deep_equal(previous, config:get())
  state.configured, state.released = true, false
  lifecycle.enable(state, save, restore)
  if changed then
    pcall(vim.api.nvim_exec_autocmds, 'User', { pattern = 'WorkspaceToolsReady' })
  end
  return M
end

---Pause automatic save/restore; existing editor buffers and saved sessions stay owned by the user.
function M.disable()
  lifecycle.disable(state)
  state.released = true
end

---Resume automatic handlers with the retained configuration.
---@return workspace_tools.Plugin
function M.enable()
  if not state.initialized then
    M.setup(config:get())
  end
  return M
end

---Reset plugin-owned state. Integrations retain their provider registrations.
function M.dispose()
  M.disable()
  if unregister_commands then
    unregister_commands()
    unregister_commands = nil
  end

  state = {
    initialized = false,
    configured = false,
    released = true,
    busy = false,
    blocked = false,
    stopped = false,
    active = nil,
    explicit = false,
    last_skip_reason = nil,
    last_error = nil,
    last_exit_save_at = nil,
  }
  config:reset()
end

return M

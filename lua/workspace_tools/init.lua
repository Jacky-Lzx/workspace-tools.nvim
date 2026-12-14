local version, dependency_error = require('workspace_tools.requirements').check()
assert(version, 'workspace-tools.nvim: ' .. (dependency_error or ''))

local M = {}
local config = require('workspace_tools.config')
local store = require('workspace_tools.store')
local session = require('workspace_tools.session')
local session_providers = require('workspace_tools.session_providers')
local notify = require('workspace_tools.notify')
local unregister_commands
local generation = 0
local state = {
  initialized = false,
  busy = false,
  blocked = false,
  stopped = false,
  active = nil,
  explicit = false,
  last_skip_reason = nil,
  last_error = nil,
  last_exit_save_at = nil,
}
local exit_save_dedupe = 0.5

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

local function operation(callback, restoring)
  if not state.initialized then
    M.setup()
  end
  if state.busy then
    return nil, 'workspace operation already in progress'
  end
  state.busy = true
  local ok, value = pcall(callback)
  state.busy = false
  if not ok then
    if restoring then
      state.blocked = true
    end
    if type(value) == 'table' and value.level == vim.log.levels.WARN and type(value.message) == 'string' then
      return nil, value.message, value.level
    end
    return nil, tostring(value)
  end
  return value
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

local function resolve(target)
  local function found(entry, description)
    if not entry then
      error({
        message = 'No saved workspace '
          .. description
          .. '. Use `:WorkspaceTools save` to create one or `:WorkspaceTools search` to choose another.',
        level = vim.log.levels.WARN,
      }, 0)
    end
    return entry
  end
  if type(target) == 'table' then
    return found(store.read(target.id), 'with ID ' .. notify.code(target.id))
  end
  if type(target) == 'string' and #target == 64 and target:match('^[a-f0-9]+$') then
    local entry = store.read(target)
    if entry then
      return entry
    end
  end
  local cwd, name = current(target)
  local description = (name ~= '' and ('named ' .. notify.code(name) .. ' ') or '') .. 'for ' .. notify.code(cwd)
  return found(store.read(store.id(cwd, name)), description)
end

---@param target_cwd? string
---@param ignore_busy? boolean
---@return string? reason
local function automatic_denied(target_cwd, ignore_busy)
  if not ignore_busy and state.busy then
    return 'busy'
  end
  if state.blocked then
    return 'blocked'
  end
  if state.stopped then
    return 'stopped'
  end
  if #vim.api.nvim_list_uis() == 0 then
    return 'no_ui'
  end
  if state.stdin then
    return 'stdin'
  end

  if not state.explicit and #state.argv > 0 then
    if #state.argv ~= 1 or vim.fn.isdirectory(state.argv[1]) ~= 1 then
      return 'file_arguments'
    end
  end

  local cwd = target_cwd or store.normalize(vim.fn.getcwd())
  for _, path in ipairs(config:get('suppressed_dirs')) do
    if cwd == store.normalize(path) then
      return 'suppressed_directory'
    end
  end

  return nil
end

---@param target_cwd? string
---@param ignore_busy? boolean
local function automatic_allowed(target_cwd, ignore_busy)
  return automatic_denied(target_cwd, ignore_busy) == nil
end

-- The quit still owns the last ordinary window when no other tab can substitute it.
local function last_window()
  if #vim.api.nvim_list_tabpages() ~= 1 or vim.api.nvim_win_get_config(0).relative ~= '' then
    return false
  end
  local ordinary = 0
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_config(win).relative == '' then
      ordinary = ordinary + 1
    end
  end
  return ordinary == 1
end

---@param ctx workspace_tools.SessionContext
---@param entry table
local function attach(ctx, entry)
  ctx.entry = store.metadata(entry)
  ctx.sidecar = function(name)
    return store.sidecar(entry.id, name)
  end
end

local function announce(event, entry, reason)
  pcall(vim.api.nvim_exec_autocmds, 'User', {
    pattern = 'WorkspaceTools' .. event,
    data = {
      entry = store.metadata(entry),
      reason = reason,
      sidecar = function(name)
        return store.sidecar(entry.id, name)
      end,
    },
  })
end

---@param opts? {name?:string}
---@param reason workspace_tools.OperationReason
---@return table? workspace, string? error, integer? level
local function save(opts, reason)
  return operation(function()
    local ctx = { reason = reason }
    return session_providers.run('save', ctx, function()
      local cwd, name = current(opts and opts.name)
      if reason == 'exit_save' then
        local denied = automatic_denied(cwd, true)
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
      announce('Saved', entry, reason)
      hooks('post_save', entry, ctx)
      return store.metadata(entry)
    end)
  end)
end

-- Exit saves are shared by QuitPre and VimLeavePre. QuitPre runs before the
-- modified-buffer check, so a blocked :qa still records the current layout.
local function record_exit_diagnostic(reason, err)
  pcall(store.write_diagnostic, {
    time = now(),
    cwd = store.normalize(vim.fn.getcwd()),
    files = session.files(),
    reason = reason,
    error = err,
  })
end

local function exit_save()
  local denied = (not config:get('auto_save') and 'auto_save_disabled') or automatic_denied()
  if not denied and #session.files() == 0 then
    denied = 'no_files'
  end
  if denied then
    state.last_skip_reason, state.last_error = denied, nil
    record_exit_diagnostic(denied)
    return
  end

  local started = now()
  if state.last_exit_save_at and started - state.last_exit_save_at < exit_save_dedupe then
    return
  end

  state.last_skip_reason = nil
  local entry, err = save(nil, 'exit_save')
  state.last_exit_save_at = now()
  if entry then
    state.last_error = nil
  elseif err then
    state.last_error = err
    record_exit_diagnostic(nil, err)
    notify.send(err)
  else
    if not state.last_skip_reason then
      state.last_skip_reason = 'cancelled'
    end
    state.last_error = nil
    record_exit_diagnostic(state.last_skip_reason)
  end
end

---Save the effective current directory, or a named workspace within it.
---@param opts? {name?:string}
---@return table? workspace, string? error, integer? level
function M.save(opts)
  return save(opts, 'manual_save')
end

---@param target table|string|nil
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
    announce('Restored', entry, reason)
    hooks('post_restore', entry, ctx)
    state.blocked = false
    if state.last_skip_reason == 'blocked' then
      state.last_skip_reason = nil
    end
    return store.metadata(entry)
  end, true)
end

---Restore by metadata, ID, name in the current directory, or current workspace.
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

function M.last()
  local items = M.list({ limit = 1 })
  if not items[1] then
    return nil, 'No saved workspaces. Use `:WorkspaceTools save` to create one.', vim.log.levels.WARN
  end
  return M.restore(items[1])
end

function M.delete(target)
  return operation(function()
    local entry = resolve(target)
    assert(vim.uv.fs_unlink(store.path(entry.id)))
    if state.active and state.active.id == entry.id then
      state.active = nil
      state.stopped = true -- do not recreate a deliberately deleted workspace on exit
    elseif store.normalize(vim.fn.getcwd()) == entry.cwd and entry.name == '' then
      state.stopped = true
    end
    announce('Deleted', entry, 'manual_delete')
    hooks('post_delete', entry, { reason = 'manual_delete' })
    return store.metadata(entry)
  end)
end

function M.stop()
  state.stopped = true
end

function M.start()
  state.stopped = false
  if state.last_skip_reason == 'stopped' then
    state.last_skip_reason = nil
  end
end

function M.status()
  return vim.deepcopy(state)
end

function M.search(opts)
  if not state.initialized then
    M.setup()
  end
  return require('workspace_tools.picker').open(opts or {})
end

function M.setup(opts)
  config:configure(opts, function()
    if not unregister_commands then
      unregister_commands = require('workspace_tools.commands').register()
    end
  end)
  generation = generation + 1
  local version = generation
  state.initialized = true
  state.argv = state.argv or vim.tbl_map(store.normalize, vim.fn.argv())
  state.stdin = state.stdin or vim.tbl_contains(vim.v.argv, '-')
  local group = vim.api.nvim_create_augroup('WorkspaceTools', { clear = true })
  vim.api.nvim_create_autocmd('StdinReadPre', {
    group = group,
    callback = function()
      state.stdin = true
    end,
  })
  local function startup()
    if generation ~= version or not state.initialized then
      return
    end
    if state.startup_done then
      return
    end
    state.startup_done = true
    if not config:get('auto_restore') then
      return
    end
    local cwd = store.normalize(vim.fn.getcwd())
    local target = #state.argv == 1 and store.normalize(state.argv[1]) or cwd
    if not automatic_allowed(target) then
      return
    end
    local id = store.id(target, '')
    if vim.fn.filereadable(store.path(id)) == 1 then
      local _, err, level = restore({ id = id }, 'auto_restore')
      if err then
        notify.send(err, level)
      end
    end
  end
  if vim.v.vim_did_enter == 1 then
    vim.schedule(startup)
  else
    vim.api.nvim_create_autocmd('VimEnter', { group = group, once = true, callback = startup })
  end
  vim.api.nvim_create_autocmd('QuitPre', {
    group = group,
    callback = function()
      if last_window() then
        exit_save()
      end
    end,
  })
  vim.api.nvim_create_autocmd('VimLeavePre', { group = group, callback = exit_save })
  pcall(vim.api.nvim_exec_autocmds, 'User', { pattern = 'WorkspaceToolsReady' })
  return M
end

-- Pause automatic save/restore; existing editor buffers and saved sessions stay owned by the user.
function M.disable()
  generation = generation + 1
  pcall(vim.api.nvim_del_augroup_by_name, 'WorkspaceTools')
  state.initialized = false
end

function M.enable()
  if not state.initialized then
    M.setup(config:get())
  end
  return M
end

function M.dispose()
  M.disable()
  if unregister_commands then
    unregister_commands()
    unregister_commands = nil
  end
  state = {
    initialized = false,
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

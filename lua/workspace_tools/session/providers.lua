local M = {}

---@class workspace_tools.SessionContext
---@field entry? workspace_tools.Metadata Entry metadata when the save or restore target is known.
---@field reason workspace_tools.OperationReason
---@field error? string Primary failure, available to after callbacks.
---@field cancelled? boolean Set by a before_save callback to skip the operation.
---@field sidecar? fun(name: string): string Private path for workspace-scoped plugin state.

---@class workspace_tools.SessionProvider
---@field name string Unique provider name.
---@field priority? number Lower values run earlier; after callbacks run in reverse order.
---@field before_save? fun(ctx: workspace_tools.SessionContext): any
---@field after_save? fun(ctx: workspace_tools.SessionContext, state: any)
---@field before_capture? fun(ctx: workspace_tools.SessionContext): any
---@field after_capture? fun(ctx: workspace_tools.SessionContext, state: any)
---@field before_restore? fun(ctx: workspace_tools.SessionContext): any
---@field after_restore? fun(ctx: workspace_tools.SessionContext, state: any)
---@field owns_buffer? fun(buf: integer): boolean

local registered = {}
local phases = { 'save', 'capture', 'restore' }

local function ordered()
  local list = {}
  for index, provider in ipairs(registered) do
    list[#list + 1] = { provider = provider, index = index }
  end

  table.sort(list, function(a, b)
    local a_priority, b_priority = a.provider.priority or 0, b.provider.priority or 0
    if a_priority ~= b_priority then
      return a_priority < b_priority
    end
    return a.index < b.index
  end)

  return list
end

local function error_text(err)
  if type(err) == 'table' and type(err.message) == 'string' then
    return err.message
  end
  return tostring(err)
end

local function combined(primary, teardown)
  if teardown then
    return error_text(primary) .. '\n' .. tostring(teardown)
  end
  return primary
end

---@param provider workspace_tools.SessionProvider
---@return { remove: fun(self: table) }
function M.register(provider)
  assert(type(provider) == 'table', 'session provider must be a table')
  assert(type(provider.name) == 'string' and provider.name ~= '', 'session provider needs a name')
  assert(provider.priority == nil or type(provider.priority) == 'number', 'session provider priority must be a number')
  assert(
    provider.owns_buffer == nil or type(provider.owns_buffer) == 'function',
    'session provider owns_buffer must be a function'
  )

  for _, phase in ipairs(phases) do
    for _, side in ipairs({ 'before', 'after' }) do
      local key = side .. '_' .. phase
      assert(provider[key] == nil or type(provider[key]) == 'function', key .. ' must be a function')
    end
  end

  for _, existing in ipairs(registered) do
    assert(existing.name ~= provider.name, 'duplicate session provider: ' .. provider.name)
  end

  registered[#registered + 1] = provider

  local handle = {}

  function handle:remove()
    for index, candidate in ipairs(registered) do
      if candidate == provider then
        table.remove(registered, index)
        return
      end
    end
  end

  return handle
end

---@param phase 'save'|'capture'|'restore'
---@param ctx workspace_tools.SessionContext
---@param action fun(): any
---@return any
function M.run(phase, ctx, action)
  local ready = {}
  local ok, result = pcall(function()
    for _, item in ipairs(ordered()) do
      local callback = item.provider['before_' .. phase]
      if callback then
        ready[#ready + 1] = { provider = item.provider, state = callback(ctx) }
      end

      if ctx.cancelled then
        break
      end
    end

    if ctx.cancelled then
      assert(phase == 'save', 'only before_save may cancel an operation')
      return nil
    end

    return action()
  end)

  if ok then
    ctx.error = nil
  else
    ctx.error = error_text(result)
  end

  local teardown_errors = {}
  for index = #ready, 1, -1 do
    local item = ready[index]
    local callback = item.provider['after_' .. phase]
    if callback then
      local finished, err = pcall(callback, ctx, item.state)
      if not finished then
        teardown_errors[#teardown_errors + 1] = tostring(err)
      end
    end
  end

  if not ok then
    error(combined(result, #teardown_errors > 0 and table.concat(teardown_errors, '\n') or nil), 0)
  end
  if #teardown_errors > 0 then
    error(table.concat(teardown_errors, '\n'), 0)
  end

  return result
end

---@param buf integer
---@return boolean
function M.owns_buffer(buf)
  for _, provider in ipairs(registered) do
    if provider.owns_buffer and provider.owns_buffer(buf) then
      return true
    end
  end
  return false
end

return M

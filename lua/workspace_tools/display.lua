local store = require('workspace_tools.store')

local M = {}

local metadata_times = { 'created_at', 'updated_at', 'accessed_at', 'last_used_at' }

local units = {
  { 'year', 31536000 },
  { 'month', 2592000 },
  { 'day', 86400 },
  { 'hour', 3600 },
  { 'minute', 60 },
}

---Describe a whole duration in its largest unit, such as `3 hours`.
---@param seconds number
---@return string
local function duration(seconds)
  for _, unit in ipairs(units) do
    local count = math.floor(seconds / unit[2])
    if count >= 1 then
      return ('%d %s%s'):format(count, unit[1], count == 1 and '' or 's')
    end
  end

  return 'less than a minute'
end

---Format a fractional Unix timestamp as a local date-time with its age.
---@param value any Fractional Unix timestamp; other values pass through unchanged.
---@return any
function M.timestamp(value)
  if type(value) ~= 'number' then
    return value
  end

  local delta = os.time() - math.floor(value)
  local age = delta >= 0 and (duration(delta) .. ' ago') or ('in ' .. duration(-delta))
  return ('%s (%s)'):format(os.date('%Y-%m-%d %H:%M:%S', value), age)
end

---Shorten a path inside the current project and keep every other path absolute.
---@param path string
---@param root string Absolute project directory.
---@return string
local function display_path(path, root)
  if type(path) ~= 'string' then
    return path
  end

  if path == root then
    return '.'
  end

  local prefix = root:sub(-1) == '/' and root or (root .. '/')
  if path:sub(1, #prefix) == prefix then
    return path:sub(#prefix + 1)
  end

  return path
end

---Project directory that recorded paths are shown relative to.
---@param cwd any Recorded working directory; anything else means the current directory.
---@return string
local function project_root(cwd)
  if type(cwd) ~= 'string' or cwd == '' then
    return store.normalize(vim.fn.getcwd())
  end

  return store.normalize(cwd)
end

---Rewrite recorded file paths relative to a project directory.
---@param files any
---@param cwd? any Project directory of the record; defaults to the current directory.
---@return any
function M.files(files, cwd)
  if type(files) ~= 'table' then
    return files
  end

  local root = project_root(cwd)
  local result = {}
  for index, path in ipairs(files) do
    result[index] = display_path(path, root)
  end

  return result
end

---Format workspace metadata for inspection.
---@param metadata any
---@return any
function M.metadata(metadata)
  if type(metadata) ~= 'table' then
    return metadata
  end

  local result = vim.deepcopy(metadata)
  for _, field in ipairs(metadata_times) do
    if result[field] ~= nil then
      result[field] = M.timestamp(result[field])
    end
  end
  result.files = M.files(result.files, metadata.cwd)

  return result
end

---Format the persisted exit-save diagnostic for inspection.
---@param entry any
---@return any
function M.diagnostic(entry)
  if type(entry) ~= 'table' then
    return entry
  end

  local result = vim.deepcopy(entry)
  result.time = M.timestamp(result.time)
  if result.files ~= nil then
    result.files = M.files(result.files, entry.cwd)
  end

  return result
end

---Format lifecycle state for inspection.
---@param state any
---@return any
function M.state(state)
  if type(state) ~= 'table' then
    return state
  end

  local result = vim.deepcopy(state)
  if result.last_exit_save_at ~= nil then
    result.last_exit_save_at = M.timestamp(result.last_exit_save_at)
  end
  if result.active ~= nil then
    result.active = M.metadata(result.active)
  end

  return result
end

return M

local file = require('base_tools.file')
local base_path = require('base_tools.path')

local M = {}

---A saved workspace bundle as handled by this module.
---@class workspace_tools.Entry
---@field version integer Bundle format version; currently `1`.
---@field id string SHA-256 of `cwd` and `name`; also names the bundle file.
---@field cwd string Absolute working directory of the workspace.
---@field name string Workspace name; an empty string is the unnamed default.
---@field session string Native session script, plaintext in memory and Base64 on disk.
---@field files string[] Absolute paths recorded with the session.
---@field created_at number Fractional Unix timestamp of creation.
---@field updated_at number Fractional Unix timestamp of the last save.
---@field accessed_at number Fractional Unix timestamp of the last save or restore.

---The on-disk form of an entry, with its session script Base64-encoded.
---@class workspace_tools.StoredEntry: workspace_tools.Entry
---@field session string Base64-encoded native session script.
---@field session_encoding 'base64' Encoding marker for `session`.

---An entry without its session script, with fields derived for display.
---@class workspace_tools.Metadata
---@field version integer Bundle format version; currently `1`.
---@field id string SHA-256 of `cwd` and `name`; also names the bundle file.
---@field cwd string Absolute working directory of the workspace.
---@field name string Workspace name; an empty string is the unnamed default.
---@field files string[] Absolute paths recorded with the session.
---@field created_at number Fractional Unix timestamp of creation.
---@field updated_at number Fractional Unix timestamp of the last save.
---@field accessed_at number Fractional Unix timestamp of the last save or restore.
---@field last_used_at number Most recent of `updated_at` and `accessed_at`; the history sort key.
---@field missing boolean `true` when `cwd` no longer exists.
---@field search string Precomputed fuzzy-search text: the name, then `cwd`.

---Resolve a path to absolute form, following symlinks when possible.
---@param value string Path to normalize; an empty string means the current directory.
---@return string path
function M.normalize(value)
  -- fnamemodify(':p') resolved an empty path to the current directory.
  local absolute = base_path.absolute(value == '' and vim.fn.getcwd() or value)
  return vim.uv.fs_realpath(absolute) or absolute
end

---Directory that holds the workspace bundles.
---@return string path
function M.directory()
  return M.normalize(require('workspace_tools.config'):get('directory'))
end

---Stable identifier for a workspace.
---@param cwd string Absolute working directory.
---@param name string Workspace name; an empty string is the unnamed default.
---@return string id 64-character lowercase SHA-256 hex digest.
function M.id(cwd, name)
  return vim.fn.sha256(cwd .. '\n' .. name)
end

---Bundle path for a workspace ID.
---@param id string 64-character lowercase SHA-256 hex digest.
---@return string path
function M.path(id)
  assert(type(id) == 'string' and id:match('^[a-f0-9]+$') and #id == 64, 'invalid workspace id')
  return M.directory() .. '/' .. id .. '.json'
end

---Create the bundle directory when it is missing.
function M.prepare()
  -- Vim expects a numeric `prot`, but the generated annotation types it as a string.
  ---@diagnostic disable-next-line: param-type-mismatch
  assert(vim.fn.mkdir(M.directory(), 'p', 448) == 1 or vim.fn.isdirectory(M.directory()) == 1, 'cannot create store')
end

local diagnostic_file = 'last-exit.log'

---@class workspace_tools.ExitDiagnostic
---@field time number
---@field cwd? string
---@field files? string[]
---@field reason? string
---@field error? string

---Path of the persisted last exit-save diagnostic.
---@return string path
function M.diagnostic_path()
  return M.directory() .. '/' .. diagnostic_file
end

---Persist the latest skipped or failed exit save without touching workspace records.
---@param entry workspace_tools.ExitDiagnostic
---@return boolean? ok
---@return string? error
function M.write_diagnostic(entry)
  M.prepare()
  local ok, encoded = pcall(vim.json.encode, entry)
  if not ok then
    return nil, tostring(encoded)
  end

  return file.write_atomic(M.diagnostic_path(), encoded)
end

---Remove the persisted diagnostic after a successful save.
function M.clear_diagnostic()
  local path = M.diagnostic_path()
  if vim.fn.filereadable(path) == 1 then
    pcall(vim.uv.fs_unlink, path)
  end
end

---Read the persisted last exit-save diagnostic.
---@return workspace_tools.ExitDiagnostic? entry
function M.read_diagnostic()
  local path = M.diagnostic_path()
  if vim.fn.filereadable(path) == 0 then
    return nil
  end

  local ok, entry = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(path), '\n'))
  end)

  if
    not ok
    or type(entry) ~= 'table'
    or type(entry.time) ~= 'number'
    or (entry.reason ~= nil and type(entry.reason) ~= 'string')
    or (entry.error ~= nil and type(entry.error) ~= 'string')
    or (entry.cwd ~= nil and type(entry.cwd) ~= 'string')
    or (entry.files ~= nil and not vim.islist(entry.files))
  then
    return nil
  end

  return entry
end

---Private sidecar path for plugin state associated with a workspace.
---@param id string 64-character lowercase SHA-256 hex digest.
---@param name string Safe file name segment, such as `'tasks'`.
---@return string path
function M.sidecar(id, name)
  assert(type(id) == 'string' and id:match('^[a-f0-9]+$') and #id == 64, 'invalid workspace id')
  assert(type(name) == 'string' and name:match('^[%w_.-]+$'), 'invalid sidecar name')
  M.prepare()
  return M.directory() .. '/' .. id .. '.' .. name .. '.json'
end

---Create the bundle directory and return a unique private temporary path.
---@param suffix string Suffix including its leading dot, such as `'.vim'`.
---@return string path
function M.temporary(suffix)
  M.prepare()
  return M.directory() .. '/.tmp-' .. vim.fn.getpid() .. '-' .. tostring(vim.uv.hrtime()) .. suffix
end

-- Session temporaries and atomic-write temporaries both carry their writer's pid.
local temporary_patterns = { '^%.tmp%-(%d+)%-', '%.tmp%-(%d+)%-%d+$' }

---@param pid integer
---@return boolean alive
local function process_alive(pid)
  local ok, result = pcall(vim.uv.kill, pid, 0)
  return ok and result == 0
end

---Remove temporary files left behind by processes that are no longer running.
---@return integer removed
function M.clean_temporaries()
  local directory = M.directory()
  if vim.fn.isdirectory(directory) == 0 then
    return 0
  end

  local removed = 0
  for name, kind in vim.fs.dir(directory) do
    if kind == 'file' then
      for _, pattern in ipairs(temporary_patterns) do
        local pid = tonumber(name:match(pattern) or '')
        if pid then
          if not process_alive(pid) and vim.uv.fs_unlink(directory .. '/' .. name) then
            removed = removed + 1
          end
          break
        end
      end
    end
  end

  return removed
end

-- Exclusive, private temporary files; rename commits a complete bundle in one step.
---Write a new private file exclusively, failing when the path already exists.
---@param path string
---@param data string
function M.write_file(path, data)
  assert(file.write_exclusive(path, data))
end

---Persist an entry, encoding its session and replacing the bundle atomically.
---@param entry workspace_tools.Entry
function M.write(entry)
  local bundle = vim.deepcopy(entry)
  ---@cast bundle workspace_tools.StoredEntry
  -- mksession's bytewise quoting of UTF-8 option values is not itself valid UTF-8.
  bundle.session = vim.base64.encode(entry.session)
  bundle.session_encoding = 'base64'

  M.prepare()

  local written, err = file.write_atomic(M.path(entry.id), vim.json.encode(bundle))
  assert(written, err)
end

---Load and validate a bundle, leaving its session script encoded.
---@param id string 64-character lowercase SHA-256 hex digest.
---@return workspace_tools.StoredEntry? entry `nil` when no bundle exists; invalid bundles raise.
local function load(id)
  local path = M.path(id)
  if vim.fn.filereadable(path) == 0 then
    return nil
  end

  local entry = vim.json.decode(table.concat(vim.fn.readfile(path), '\n'))
  assert(type(entry) == 'table' and entry.version ~= nil, 'invalid workspace bundle: ' .. path)
  assert(entry.version == 1, 'unsupported workspace bundle version ' .. tostring(entry.version) .. ': ' .. path)
  assert(
    entry.id == id
      and type(entry.cwd) == 'string'
      and type(entry.name) == 'string'
      and M.id(entry.cwd, entry.name) == id
      and type(entry.session) == 'string'
      and entry.session_encoding == 'base64'
      and type(entry.files) == 'table'
      and type(entry.updated_at) == 'number'
      and type(entry.created_at) == 'number'
      and type(entry.accessed_at) == 'number',
    'invalid workspace bundle: ' .. path
  )

  for _, path_ in ipairs(entry.files) do
    assert(type(path_) == 'string', 'invalid workspace file list')
  end

  return entry
end

---Load a bundle and validate its contents.
---@param id string 64-character lowercase SHA-256 hex digest.
---@return workspace_tools.Entry? entry `nil` when no bundle exists; invalid bundles raise.
function M.read(id)
  local entry = load(id)
  if not entry then
    return nil
  end

  entry.session = vim.base64.decode(entry.session)
  entry.session_encoding = nil

  return entry
end

---Load bundle metadata without decoding its session script.
---@param id string 64-character lowercase SHA-256 hex digest.
---@return workspace_tools.Metadata? metadata `nil` when no bundle exists; invalid bundles raise.
function M.read_metadata(id)
  local entry = load(id)
  if not entry then
    return nil
  end

  return M.metadata(entry)
end

---Remove the bundle for a workspace ID.
---@param id string
function M.delete(id)
  assert(vim.uv.fs_unlink(M.path(id)))
end

---Remove the sidecar files of a workspace ID, leaving other workspaces untouched.
---@param id string 64-character lowercase SHA-256 hex digest.
function M.delete_sidecars(id)
  assert(type(id) == 'string' and id:match('^[a-f0-9]+$') and #id == 64, 'invalid workspace id')
  local directory = M.directory()
  local pattern = '^' .. id .. '%.([%w_.-]+)%.json$'
  for name, kind in vim.fs.dir(directory) do
    if kind == 'file' and name:match(pattern) then
      pcall(vim.uv.fs_unlink, directory .. '/' .. name)
    end
  end
end

---Build metadata from an entry, omitting its session script and adding derived display fields.
---@param entry workspace_tools.Entry
---@return workspace_tools.Metadata metadata
function M.metadata(entry)
  ---@type workspace_tools.Metadata
  local result = {
    version = entry.version,
    id = entry.id,
    cwd = entry.cwd,
    name = entry.name,
    files = vim.deepcopy(entry.files),
    created_at = entry.created_at,
    updated_at = entry.updated_at,
    accessed_at = entry.accessed_at,
    last_used_at = math.max(entry.updated_at, entry.accessed_at),
    missing = vim.fn.isdirectory(entry.cwd) == 0,
    search = (entry.name == '' and '' or entry.name .. ' ') .. entry.cwd,
  }
  return result
end

---List bundle metadata in most-recently-used order.
---@return workspace_tools.Metadata[] items
---@return string[] errors Corrupt bundles that were skipped.
function M.list()
  local items, errors = {}, {}

  if vim.fn.isdirectory(M.directory()) == 0 then
    return items, errors
  end

  for name, kind in vim.fs.dir(M.directory()) do
    local id = name:match('^([a-f0-9]+)%.json$')
    if kind == 'file' and id and #id == 64 then
      local ok, metadata = pcall(M.read_metadata, id)
      if ok and metadata then
        items[#items + 1] = metadata
      elseif not ok then
        errors[#errors + 1] = tostring(metadata)
      end
    end
  end

  table.sort(items, function(a, b)
    if a.last_used_at == b.last_used_at then
      return a.id < b.id
    end

    return a.last_used_at > b.last_used_at
  end)

  return items, errors
end

return M

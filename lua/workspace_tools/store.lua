local file = require('base_tools.file')
local base_path = require('base_tools.path')
local M = {}

function M.normalize(value)
  -- fnamemodify(':p') resolved an empty path to the current directory.
  local absolute = base_path.absolute(value == '' and vim.fn.getcwd() or value)
  return vim.uv.fs_realpath(absolute) or absolute
end

function M.directory()
  return M.normalize(require('workspace_tools.config'):get('directory'))
end

function M.id(cwd, name)
  return vim.fn.sha256(cwd .. '\n' .. name)
end

function M.path(id)
  assert(type(id) == 'string' and id:match('^[a-f0-9]+$') and #id == 64, 'invalid workspace id')
  return M.directory() .. '/' .. id .. '.json'
end

function M.prepare()
  assert(vim.fn.mkdir(M.directory(), 'p', 448) == 1 or vim.fn.isdirectory(M.directory()) == 1, 'cannot create store')
end

function M.temporary(suffix)
  M.prepare()
  return M.directory() .. '/.tmp-' .. vim.fn.getpid() .. '-' .. tostring(vim.uv.hrtime()) .. suffix
end

-- Exclusive, private temporary files; rename commits a complete bundle in one step.
function M.write_file(path, data)
  assert(file.write_exclusive(path, data))
end

function M.write(entry)
  local bundle = vim.deepcopy(entry)
  -- mksession's bytewise quoting of UTF-8 option values is not itself valid UTF-8.
  bundle.session = vim.base64.encode(entry.session)
  bundle.session_encoding = 'base64'
  M.prepare()
  local written, err = file.write_atomic(M.path(entry.id), vim.json.encode(bundle))
  assert(written, err)
end

function M.read(id)
  local path = M.path(id)
  if vim.fn.filereadable(path) == 0 then
    return nil
  end
  local entry = vim.json.decode(table.concat(vim.fn.readfile(path), '\n'))
  assert(
    type(entry) == 'table'
      and entry.version == 1
      and entry.id == id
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
  entry.session = vim.base64.decode(entry.session)
  entry.session_encoding = nil
  return entry
end

function M.metadata(entry)
  local result = vim.deepcopy(entry)
  result.session = nil
  result.missing = vim.fn.isdirectory(entry.cwd) == 0
  result.search = (entry.name == '' and '' or entry.name .. ' ') .. entry.cwd
  return result
end

function M.list()
  local items, errors = {}, {}
  if vim.fn.isdirectory(M.directory()) == 0 then
    return items, errors
  end
  for name, kind in vim.fs.dir(M.directory()) do
    local id = name:match('^([a-f0-9]+)%.json$')
    if kind == 'file' and id and #id == 64 then
      local ok, entry = pcall(M.read, id)
      if ok and entry then
        items[#items + 1] = M.metadata(entry)
      elseif not ok then
        errors[#errors + 1] = tostring(entry)
      end
    end
  end
  table.sort(items, function(a, b)
    local at, bt = math.max(a.accessed_at, a.updated_at), math.max(b.accessed_at, b.updated_at)
    if at == bt then
      return a.id < b.id
    end
    return at > bt
  end)
  return items, errors
end

return M

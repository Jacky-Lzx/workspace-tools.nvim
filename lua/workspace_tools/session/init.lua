local M = {}
local file = require('base_tools.file')
local store = require('workspace_tools.store')
local providers = require('workspace_tools.session.providers')

providers.register({
  name = 'workspace-tools.close-filetypes',
  priority = 1000,
  before_capture = function()
    local excluded = require('workspace_tools.config'):get('close_filetypes_on_save')
    -- Legacy fallback: close disposable UI buffers before capture.
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.tbl_contains(excluded, vim.bo[buf].filetype) then
        assert(not vim.bo[buf].modified, 'excluded buffer contains unsaved changes')
        vim.api.nvim_buf_delete(buf, { force = false })
      end
    end
  end,
})

function M.files()
  local files, seen = {}, {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].buflisted and vim.bo[buf].buftype == '' then
      local name = vim.api.nvim_buf_get_name(buf)
      if name ~= '' then
        name = require('workspace_tools.store').normalize(name)
        if not seen[name] then
          files[#files + 1], seen[name] = name, true
        end
      end
    end
  end

  table.sort(files)

  return files
end

function M.check_modified()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].modified and not providers.owns_buffer(buf) then
      error('save or discard modified buffers before restoring: ' .. vim.api.nvim_buf_get_name(buf))
    end
  end
end

---Reserve a private script before callers take responsibility for unlinking it.
---@param data string
---@return string
local function create_script(data)
  store.prepare()
  local path = file.temporary_path(store.directory(), '.vim')
  assert(file.write_exclusive(path, data))
  return path
end

---@param ctx workspace_tools.SessionContext
---@return string
function M.capture(ctx)
  return providers.run('capture', ctx or {}, function()
    -- mksession otherwise creates its output with the process umask.
    local temp = create_script('')
    local sessionoptions, current_session = vim.o.sessionoptions, vim.v.this_session
    local ok, result = pcall(function()
      vim.o.sessionoptions = require('workspace_tools.config'):get('sessionoptions')
      vim.cmd('silent mksession! ' .. vim.fn.fnameescape(temp))
      -- readfile() strips mapping <CR> bytes at line endings and translates NULs.
      -- Keep the native script byte-for-byte, including escaped control characters.
      local data, read_err = file.read_all(temp)
      assert(data, read_err)
      return data
    end)

    vim.o.sessionoptions, vim.v.this_session = sessionoptions, current_session
    vim.uv.fs_unlink(temp)
    if not ok then
      error(result, 0)
    end

    return result
  end)
end

---@param entry workspace_tools.Entry
---@param ctx workspace_tools.SessionContext
function M.restore(entry, ctx)
  ctx = ctx or { entry = store.metadata(entry) }

  return providers.run('restore', ctx, function()
    local previous, keep = {}, {}
    for _, path in ipairs(entry.files) do
      keep[path] = true
    end

    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.bo[buf].buftype == '' and vim.api.nvim_buf_get_name(buf) ~= '' then
        previous[#previous + 1] = buf
      end
    end

    local temp = create_script(entry.session)
    local hidden, current_session = vim.o.hidden, vim.v.this_session
    local ok, err = pcall(function()
      vim.o.hidden = true
      vim.api.nvim_set_current_dir(entry.cwd)
      vim.cmd('silent source ' .. vim.fn.fnameescape(temp))
    end)

    vim.o.hidden = hidden
    -- The bundle, rather than a permanent executable .vim file, owns the session.
    vim.v.this_session = current_session
    vim.uv.fs_unlink(temp)
    vim.g.SessionLoad = nil -- native sessions can leave this set after a source error
    if not ok then
      error(err, 0)
    end

    -- Native sessions retain old hidden buffers; remove those belonging to the old workspace.
    -- A cleanup step that fails must not turn a restored session into a failed restore.
    local cleanup_errors = {}
    for _, buf in ipairs(previous) do
      local cleaned, cleanup_error = pcall(function()
        if vim.api.nvim_buf_is_valid(buf) and not vim.bo[buf].modified then
          local path = store.normalize(vim.api.nvim_buf_get_name(buf))
          if not keep[path] and #vim.fn.win_findbuf(buf) == 0 and not providers.owns_buffer(buf) then
            vim.api.nvim_buf_delete(buf, { force = false })
          end
        end
      end)

      if not cleaned then
        cleanup_errors[#cleanup_errors + 1] = tostring(cleanup_error)
      end
    end

    if #cleanup_errors > 0 then
      require('workspace_tools.notify').send(
        'Could not close every buffer from the previous workspace: ' .. table.concat(cleanup_errors, '; '),
        vim.log.levels.WARN
      )
    end
  end)
end

return M

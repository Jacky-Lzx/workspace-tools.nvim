vim.opt.rtp:prepend(vim.fn.getcwd())

local api = vim.api
local M = {}

-- These scenarios own the headless editor. Restoring a session can replace
-- buffers and windows, including ones the test did not open directly.
function M.workspace(t, opts)
  assert(#api.nvim_list_uis() == 0, 'workspace fixtures require a dedicated headless process')
  local workspace = require('workspace_tools')
  local root = t:tempdir()
  local project = root .. '/project A 中文'
  vim.fn.mkdir(project, 'p')
  local cwd = vim.fn.getcwd(-1)
  t:defer(function()
    api.nvim_set_current_dir(cwd)
  end)
  t:defer(function()
    vim.cmd('silent! tabonly! | silent! only! | enew!')
    local current = api.nvim_get_current_buf()
    for _, buf in ipairs(api.nvim_list_bufs()) do
      if buf ~= current and api.nvim_buf_is_valid(buf) then
        api.nvim_buf_delete(buf, { force = true })
      end
    end
  end)
  t:defer(workspace.dispose)
  api.nvim_set_current_dir(project)
  local directory = root .. '/state with spaces'
  workspace.setup(vim.tbl_extend('force', { directory = directory, auto_save = false }, opts or {}))
  return { root = root, cwd = project, directory = directory }
end

function M.edit(name, lines)
  assert(vim.fn.writefile(lines or { 'one' }, name) == 0)
  vim.cmd.edit(vim.fn.fnameescape(name))
  return api.nvim_get_current_buf()
end

function M.provider(t, spec)
  local handle = require('workspace_tools').register_session_provider(spec)
  t:defer(function()
    handle:remove()
  end)
end

return M

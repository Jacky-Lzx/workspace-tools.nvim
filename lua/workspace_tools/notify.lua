local context = require('workspace_tools.context')
local M = {}

function M.send(message, level)
  context:notify(message, level or vim.log.levels.ERROR, { title = 'workspace-tools', markdown = true })
end

function M.code(value)
  local size = 1
  for ticks in value:gmatch('`+') do
    size = math.max(size, #ticks + 1)
  end
  local fence = string.rep('`', size)
  return fence .. ' ' .. value .. ' ' .. fence
end

function M.success(message, short)
  -- Keep Neovim's default echo on one line while preserving the full notification body.
  local text = vim.fn.strdisplaywidth('workspace-tools.nvim: ' .. message) < vim.o.columns and message or short
  context:notify(text, vim.log.levels.INFO, { title = 'workspace-tools', markdown = true, body = message })
end

function M.result(action, entry, err, level)
  if entry then
    local label = entry.name ~= '' and entry.name or vim.fn.fnamemodify(entry.cwd, ':~')
    M.success(action .. ' workspace ' .. M.code(label), action)
  elseif err then
    M.send(err, level)
  end
end

return M

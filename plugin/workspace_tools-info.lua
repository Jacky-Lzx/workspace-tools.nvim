-- Explicit inspection does not configure or start the plugin.
if not require('workspace_tools.requirements').check() then
  return
end

local context = require('workspace_tools.context')
require('workspace_tools.user_command').create('WorkspaceInfo', function()
  context:notify(
    vim.inspect({
      state = require('workspace_tools').status(),
      directory = require('workspace_tools.store').directory(),
      records = { require('workspace_tools.store').list() },
    }),
    vim.log.levels.INFO,
    { filetype = 'lua' }
  )
end, { desc = 'Inspect configuration and current runtime state' })

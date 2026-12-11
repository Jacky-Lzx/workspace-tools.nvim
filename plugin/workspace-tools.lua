if vim.g.loaded_workspace_tools then
  return
end
local version, err = require('workspace_tools.requirements').check()
if not version then
  vim.notify(err, vim.log.levels.ERROR, { title = 'workspace-tools', markdown = true })
  return
end
require('workspace_tools.commands').register()
vim.g.loaded_workspace_tools = true

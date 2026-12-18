vim.opt.rtp:prepend(vim.fn.getcwd())
local api = vim.api
vim.cmd('runtime! plugin/*.lua')
assert(vim.fn.exists(':WorkspaceTools') == 0, 'runtime scripts registered a command before setup')
local workspace = require('workspace_tools')
assert(vim.fn.exists(':WorkspaceTools') == 0, 'require registered a command before setup')
assert(not package.loaded['workspace_tools.commands'], 'require loaded the command module before setup')
local user_command_runs = 0
api.nvim_create_user_command('WorkspaceTools', function()
  user_command_runs = user_command_runs + 1
end, {})
local config = require('workspace_tools.config')
local options = config:get()
local ok, err = pcall(workspace.setup, { auto_save = false })
assert(not ok and err:find('Command already exists: WorkspaceTools', 1, true), err)
assert(vim.deep_equal(config:get(), options) and not workspace.status().initialized)
vim.cmd('WorkspaceTools')
assert(user_command_runs == 1, 'setup replaced an existing command')
api.nvim_del_user_command('WorkspaceTools')

local ready = 0
api.nvim_create_autocmd('User', {
  pattern = 'WorkspaceToolsReady',
  callback = function()
    ready = ready + 1
  end,
})
workspace.setup({ auto_save = false })
assert(ready == 1, 'the first setup must announce readiness')
local commands = api.nvim_get_commands({})
assert(commands.WorkspaceTools)
for _, name in ipairs({ 'Save', 'Restore', 'Search', 'Last', 'Delete', 'Stop', 'Start', 'Info' }) do
  assert(not commands['Workspace' .. name], 'registered a legacy top-level command')
end
workspace.setup({ auto_save = false })
assert(vim.deep_equal(api.nvim_get_commands({}).WorkspaceTools, commands.WorkspaceTools))
assert(ready == 1, 'an unchanged setup must not announce readiness again')
assert(not package.loaded['selection_tools.command_menu'], 'startup loaded the optional command menu')

local candidates = vim.fn.getcompletion('WorkspaceTools ', 'cmdline')
assert(
  vim.deep_equal(
    candidates,
    { 'save', 'restore', 'search', 'last', 'delete', 'delete!', 'stop', 'start', 'info', 'info_all', 'menu' }
  )
)
assert(vim.deep_equal(vim.fn.getcompletion('WorkspaceTools re', 'cmdline'), { 'restore' }))

-- A name shaped like an ID falls back to a name. Confirmation keeps the
-- original ID even if another workspace with the same name becomes active.
local cwd = vim.fn.getcwd()
local project = vim.fn.tempname()
local other = project .. '/other'
vim.fn.mkdir(other, 'p')
local name = string.rep('a', 64)
api.nvim_set_current_dir(project)
local default = assert(workspace.save())
local selected = assert(workspace.save({ name = name }))
local body
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function(_, level, opts)
  assert(level == vim.log.levels.INFO and opts.filetype == 'lua')
  body = opts.body
end
vim.cmd('WorkspaceTools info')
assert(body == vim.inspect(selected), 'info should display only the active workspace metadata')
local confirm
local select = require('base_tools.select')
local original_confirm = select.confirm
select.confirm = function(opts, on_choice)
  assert(opts.prompt == 'Delete workspace ' .. name .. '?')
  assert(opts.yes_label == 'Delete' and opts.no_label == 'Cancel')
  confirm = on_choice
end
vim.cmd('WorkspaceTools delete ' .. name)
api.nvim_set_current_dir(other)
local active = assert(workspace.save({ name = name }))
assert(confirm, 'delete must prompt for a hex-shaped workspace name')
confirm(true)
select.confirm = original_confirm
local store = require('workspace_tools.store')
assert(not store.read(selected.id) and store.read(active.id))
api.nvim_set_current_dir(project)
vim.cmd('WorkspaceTools info')
assert(body == vim.inspect(default), 'info should use the unnamed workspace in the current directory')
vim.cmd('WorkspaceTools info_all')
assert(body:find(default.id, 1, true) and body:find(active.id, 1, true))
assert(body:find('state = {', 1, true) and body:find('records = {', 1, true))
api.nvim_set_current_dir(cwd)

workspace.disable()
local picked
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.select = function(items, opts, on_choice)
  assert(opts.prompt == 'WorkspaceTools')
  assert(#items == 9)
  local by_id = {}
  for _, item in ipairs(items) do
    assert(item.label ~= item.id)
    by_id[item.id] = item
  end
  assert(by_id.delete and not by_id['delete!'])
  assert(by_id.info and by_id.info_all)
  if picked then
    on_choice(by_id[picked])
  else
    on_choice(nil)
  end
end
vim.cmd('WorkspaceTools')
assert(not workspace.status().initialized, 'cancelling the menu resumed automatic operations')
picked = 'info_all'
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function(_, level, opts)
  assert(level == vim.log.levels.INFO and opts.filetype == 'lua')
  assert(opts.body:find('initialized = false', 1, true))
end
vim.cmd('WorkspaceTools menu')
assert(not workspace.status().initialized, 'inspecting resumed automatic operations')

-- Manual operations keep released automation off and retain the configuration.
local configured = config:get()
local notify = vim.notify
---@diagnostic disable-next-line: duplicate-set-field
vim.notify = function() end
vim.api.nvim_set_current_dir(project)
local after_disable = assert(workspace.save({ name = 'after-disable' }))
assert(not workspace.status().initialized, 'manual save resumed automatic operations')
assert(vim.deep_equal(config:get(), configured), 'manual save reset the configuration')
assert(vim.fn.exists('#WorkspaceTools') == 0, 'manual save recreated handlers')
workspace.search({ picker = function() end })
assert(not workspace.status().initialized, 'manual search resumed automatic operations')
assert(workspace.delete({ id = after_disable.id }))
assert(not workspace.status().initialized, 'manual delete resumed automatic operations')
assert(vim.deep_equal(config:get(), configured), 'manual delete reset the configuration')
vim.notify = notify

api.nvim_create_user_command('WorkspaceTools', function()
  user_command_runs = user_command_runs + 1
end, { force = true })
workspace.dispose()
vim.cmd('WorkspaceTools')
assert(user_command_runs == 2, 'dispose removed a replacement command')
print('Workspace command: explicit setup, ownership, subcommands, completion, menu and inspection passed')

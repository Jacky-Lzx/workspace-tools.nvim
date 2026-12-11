vim.opt.rtp:prepend(vim.fn.getcwd())
local entry = 'plugin/workspace-tools.lua'
local api = vim.api
local user_command_runs = 0
api.nvim_create_user_command('WorkspaceTools', function()
  user_command_runs = user_command_runs + 1
end, {})
local ok, err = pcall(dofile, entry)
assert(not ok and err:find('Command already exists: WorkspaceTools', 1, true), err)
vim.cmd('WorkspaceTools')
assert(user_command_runs == 1, 'startup replaced an existing command')
api.nvim_del_user_command('WorkspaceTools')

dofile(entry)
local commands = api.nvim_get_commands({})
assert(commands.WorkspaceTools)
for _, name in ipairs({ 'Save', 'Restore', 'Search', 'Last', 'Delete', 'Stop', 'Start', 'Info' }) do
  assert(not commands['Workspace' .. name], 'registered a legacy top-level command')
end
dofile(entry)
assert(vim.deep_equal(api.nvim_get_commands({}).WorkspaceTools, commands.WorkspaceTools))
assert(not package.loaded.workspace_tools, 'registering commands loaded the workspace API')
assert(not package.loaded['selection_tools.command_menu'], 'startup loaded the optional command menu')

local candidates = vim.fn.getcompletion('WorkspaceTools ', 'cmdline')
assert(
  vim.deep_equal(
    candidates,
    { 'save', 'restore', 'search', 'last', 'delete', 'delete!', 'stop', 'start', 'info', 'menu' }
  )
)
assert(vim.deep_equal(vim.fn.getcompletion('WorkspaceTools re', 'cmdline'), { 'restore' }))
assert(not package.loaded.workspace_tools, 'completing subcommands loaded the workspace API')

local picked
vim.ui.select = function(items, opts, on_choice)
  assert(opts.prompt == 'WorkspaceTools')
  assert(#items == 8)
  local by_id = {}
  for _, item in ipairs(items) do
    assert(item.label ~= item.id)
    by_id[item.id] = item
  end
  assert(by_id.delete and not by_id['delete!'])
  if picked then
    on_choice(by_id[picked])
  else
    on_choice(nil)
  end
end
vim.cmd('WorkspaceTools')
assert(not package.loaded.workspace_tools, 'cancelling the menu loaded the workspace API')
picked = 'info'
vim.notify = function(_, level, opts)
  assert(level == vim.log.levels.INFO and opts.filetype == 'lua')
  assert(opts.body:find('initialized = false', 1, true))
end
vim.cmd('WorkspaceTools menu')
assert(package.loaded.workspace_tools and not require('workspace_tools').status().initialized)
print('Workspace command: collision, cold startup, subcommands, completion, menu and inspection passed')

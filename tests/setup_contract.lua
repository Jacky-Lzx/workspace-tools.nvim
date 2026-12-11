vim.opt.rtp:prepend(vim.fn.getcwd())
local workspace = require('workspace_tools')
local config = require('workspace_tools.config')
local defaults = config:get()
local opts = {
  directory = vim.fn.tempname(),
  auto_save = false,
  auto_restore = false,
  suppressed_dirs = {},
  close_filetypes_on_save = { 'checkhealth' },
  picker = function() end,
  hooks = { pre_save = { function() end } },
}
local before = vim.deepcopy(opts)
workspace.setup(opts)
assert(vim.deep_equal(opts, before))
opts.hooks.pre_save[1] = function()
  error('caller mutated its input')
end
local configured = config:get()
assert(vim.deep_equal(configured.suppressed_dirs, {}))
assert(vim.deep_equal(configured.close_filetypes_on_save, { 'checkhealth' }))
assert(configured.picker == before.picker)
assert(configured.hooks.pre_save[1] == before.hooks.pre_save[1])
assert(vim.deep_equal(configured.hooks.post_save, {}))
local snapshot = config:get()
snapshot.close_filetypes_on_save[1] = 'changed'
assert(vim.deep_equal(config:get(), configured), 'Changing a snapshot changed live options')
local handlers = vim.api.nvim_get_autocmds({ group = 'WorkspaceTools' })
for _, invalid in ipairs({
  { false, 'options' },
  { { directory = '' }, 'directory' },
  { { auto_save = 'yes' }, 'auto_save' },
  { { auto_restore = 0 }, 'auto_restore' },
  { { suppressed_dirs = { true } }, 'suppressed_dirs' },
  { { close_filetypes_on_save = { invalid = true } }, 'close_filetypes_on_save' },
  { { sessionoptions = false }, 'sessionoptions' },
  { { picker = 'unknown' }, 'picker' },
  { { hooks = true }, 'hooks' },
  { { hooks = { pre_save = { 'bad' } } }, 'hooks.pre_save' },
}) do
  local ok, err = pcall(workspace.setup, invalid[1])
  assert(not ok and err:find(invalid[2], 1, true), err)
  assert(vim.deep_equal(configured, config:get()), 'Invalid setup replaced configuration')
  assert(
    vim.deep_equal(handlers, vim.api.nvim_get_autocmds({ group = 'WorkspaceTools' })),
    'Invalid setup removed handlers'
  )
end
workspace.setup(before)
assert(#handlers == #vim.api.nvim_get_autocmds({ group = 'WorkspaceTools' }))
workspace.disable()
workspace.disable()
assert(vim.fn.exists('#WorkspaceTools') == 0)
assert(vim.fn.exists(':WorkspaceTools') == 2)
workspace.enable()
assert(vim.deep_equal(config:get(), configured))
workspace.dispose()
workspace.dispose()
assert(vim.fn.exists('#WorkspaceTools') == 0)
assert(vim.fn.exists(':WorkspaceTools') == 0)
assert(vim.deep_equal(config:get(), defaults))
workspace.setup()
assert(vim.fn.exists(':WorkspaceTools') == 2)
assert(vim.deep_equal(config:get(), defaults))
workspace.dispose()
print('Workspace lifecycle: configuration isolation, invalid setup, repeat setup, disable/enable and disposal passed')

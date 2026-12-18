local test = require('base_tools.test')
local workspace = require('workspace_tools')
local config = require('workspace_tools.config')
local defaults = config:get()

test.it('exposes the plugin version through both modules', function()
  test.eq(require('workspace_tools.version'), workspace.version)
  assert(vim.version.parse(workspace.version, { strict = true }))
end)

test.it('rejects Neovim versions older than 0.13', function(t)
  local has = vim.fn.has
  t:stub(vim.fn, 'has', function(feature)
    if feature == 'nvim-0.13' then
      return 0
    end
    return has(feature)
  end)
  local version, err = require('workspace_tools.requirements').check()
  test.is_nil(version)
  test.eq('Neovim 0.13+ is required', err)
end)

test.describe('workspace.setup', function()
  local opts, configured
  test.before_each(function(t)
    opts = {
      directory = t:tempdir(),
      auto_save = false,
      auto_restore = false,
      suppressed_dirs = {},
      close_filetypes_on_save = { 'checkhealth' },
      picker = 'builtin',
      hooks = { pre_save = { function() end } },
    }
    local before = vim.deepcopy(opts)
    t:defer(workspace.dispose)
    workspace.setup(opts)
    test.eq(before, opts)
    configured = config:get()
  end)

  test.it('isolates user options and returned snapshots', function()
    local hook = opts.hooks.pre_save[1]
    opts.hooks.pre_save[1] = function()
      error('caller mutated its input')
    end
    test.eq({}, configured.suppressed_dirs)
    test.eq({ 'checkhealth' }, configured.close_filetypes_on_save)
    test.eq(opts.picker, configured.picker)
    test.same_ref(hook, config:get().hooks.pre_save[1])
    test.eq({}, configured.hooks.post_save)
    local snapshot = config:get()
    snapshot.close_filetypes_on_save[1] = 'changed'
    test.eq(configured, config:get(), 'Changing a snapshot changed live options')
  end)

  test.it('keeps configuration and handlers after invalid setup', function()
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
      test.raises(invalid[2], function()
        workspace.setup(invalid[1])
      end)
      test.eq(configured, config:get(), 'Invalid setup replaced configuration')
      test.eq(handlers, vim.api.nvim_get_autocmds({ group = 'WorkspaceTools' }), 'Invalid setup removed handlers')
    end
  end)

  test.it('supports repeated setup, disable, enable and disposal', function()
    local handlers = vim.api.nvim_get_autocmds({ group = 'WorkspaceTools' })
    workspace.setup(opts)
    test.eq(#handlers, #vim.api.nvim_get_autocmds({ group = 'WorkspaceTools' }))
    workspace.disable()
    workspace.disable()
    test.eq(0, vim.fn.exists('#WorkspaceTools'))
    test.eq(2, vim.fn.exists(':WorkspaceTools'))
    workspace.enable()
    test.eq(configured, config:get())
    workspace.dispose()
    workspace.dispose()
    test.eq(0, vim.fn.exists('#WorkspaceTools'))
    test.eq(0, vim.fn.exists(':WorkspaceTools'))
    test.eq(defaults, config:get())
    workspace.setup()
    test.eq(2, vim.fn.exists(':WorkspaceTools'))
    test.eq(defaults, config:get())
  end)
end)

test.run()

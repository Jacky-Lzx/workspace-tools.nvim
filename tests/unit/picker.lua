local test = require('base_tools.test')
local helpers = dofile('tests/helpers.lua')
local workspace = require('workspace_tools')

test.it('releases results when the input float fails', function(t)
  helpers.workspace(t)
  assert(workspace.save())
  local float = require('base_tools.float')
  local open_float = float.open
  local results_window, results_buffer
  t:stub(float, 'open', function(opts)
    if opts.enter then
      error('input float failed')
    end
    local result = open_float(opts)
    results_window, results_buffer = result.win, result.buf
    return result
  end)
  test.raises('input float failed', function()
    workspace.search({ picker = 'builtin' })
  end)
  assert(results_window and not vim.api.nvim_win_is_valid(results_window), 'results window leaked')
  assert(results_buffer and not vim.api.nvim_buf_is_valid(results_buffer), 'results buffer leaked')
end)

test.it('keeps the full builtin list on automatic fallback and rejects an unavailable explicit backend', function(t)
  helpers.workspace(t)
  assert(workspace.save({ name = 'alpha' }))
  assert(workspace.save({ name = 'beta' }))
  t:mock_module('selection_tools', nil)
  t:stub(package.preload, 'selection_tools', function()
    error('missing picker')
  end)
  local builtin = t:stub(require('workspace_tools.picker.builtin'), 'open')
  workspace.search({ picker = 'auto', query = 'alpha' })
  test.eq(2, #builtin.calls[1][1])
  test.eq('alpha', builtin.calls[1][2].query)
  test.raises('selection-tools.nvim is unavailable', function()
    workspace.search({ picker = 'selection' })
  end)
  test.eq(1, builtin:count())
end)

test.it('passes filtered items and the backend result through the selection adapter', function(t)
  helpers.workspace(t)
  assert(workspace.save({ name = 'alpha' }))
  assert(workspace.save({ name = 'beta' }))
  local handle = {}
  local function component(opts)
    return opts
  end
  t:mock_module('selection_tools.components', { text = component, path = component, time = component })
  t:mock_module('selection_tools', {
    select = function(items, opts, choose)
      test.eq(1, #items)
      test.eq('alpha', items[1].name)
      test.eq('Workspaces', opts.prompt)
      choose(nil)
      return handle
    end,
  })
  assert(workspace.search({ picker = 'selection', query = 'alpha' }) == handle)
end)

test.run()

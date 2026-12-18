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

test.run()

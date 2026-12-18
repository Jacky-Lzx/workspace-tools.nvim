local test = require('base_tools.test')

-- Runs inside the editor attached to the PTY. Keep picker internals here and
-- send only serializable results back to the test.
local function setup(directory, backend)
  local workspace = require('workspace_tools')
  local api = vim.api
  if backend == 'selection' then
    vim.opt.rtp:append(vim.fn.getcwd() .. '/../selection-tools.nvim')
    require('selection_tools').setup({ matcher = { backend = 'native' } })
  end
  workspace.setup({
    directory = directory .. '/store',
    auto_save = false,
    picker = backend == 'selection' and 'auto' or 'builtin',
  })
  local function project(name, file)
    local path = directory .. '/' .. name
    vim.fn.mkdir(path, 'p')
    api.nvim_set_current_dir(path)
    vim.fn.writefile({ name .. ' content', 'second' }, file)
    vim.cmd.edit(file)
  end
  project('alpha', 'one.txt')
  local alpha = assert(workspace.save())
  project('beta', 'two.txt')
  vim.cmd('tabnew two.txt')
  local beta = assert(workspace.save({ name = 'beta-target-workspace' }))
  assert(workspace.restore(alpha))

  local picker
  vim.keymap.set('n', '<F6>', function()
    picker = workspace.search()
  end)
  function _G.probe()
    local input = picker and (picker.input or picker.input_buf)
    if not input or not api.nvim_buf_is_valid(input) then
      return { closed = true, restored = workspace.status().active.id == beta.id }
    end
    local selection = backend == 'selection'
    local list = picker.list or picker.list_buf
    return {
      query = selection and picker.query or api.nvim_buf_get_lines(input, 0, 1, false)[1],
      index = selection and picker.index or api.nvim_win_get_cursor(picker.results_win)[1],
      count = selection and #picker.matches or api.nvim_buf_line_count(list),
      first = api.nvim_buf_get_lines(list, 0, 1, false)[1],
      width = api.nvim_win_get_config(picker.input_win).width,
    }
  end
  function _G.check_dates()
    if backend ~= 'selection' then
      return
    end
    vim.cmd.redraw()
    local width = api.nvim_win_get_width(picker.list_win)
    for row, index in pairs(picker.row_to_index) do
      local pos = vim.fn.screenpos(picker.list_win, row, 1)
      local screen = ''
      for col = pos.col, pos.col + width - 1 do
        screen = screen .. vim.fn.screenstring(pos.row, col)
      end
      local date = os.date('%Y-%m-%d %H:%M', picker.matches[index].item.last_used_at)
      assert(screen:find(date, 1, true), 'workspace timestamp is truncated: ' .. screen)
      local line = api.nvim_buf_get_lines(picker.list_buf, row - 1, row, false)[1]
      assert(vim.fn.strdisplaywidth(line) <= width)
    end
  end
end

local function clean(term)
  term:wait_mode('n')
  term:lua(function()
    assert(probe().closed and probe().restored)
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      assert(vim.bo[buf].filetype ~= 'workspace-tools', 'picker buffer leaked')
    end
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      assert(vim.api.nvim_win_get_config(win).relative == '', 'picker window leaked')
    end
  end)
end

for _, backend in ipairs({ 'builtin', 'selection' }) do
  test.it(backend .. ' picker handles real input, resizing, restore and cancellation', function(t)
    if backend == 'selection' and vim.fn.isdirectory('../selection-tools.nvim') == 0 then
      test.skip('selection-tools.nvim is unavailable')
    end
    local dir = t:tempdir()
    local term = t:terminal()
    term:lua(setup, dir, backend)
    local function probe()
      return term:lua('return probe()')
    end
    term:press('<F6>')
    term:wait_mode('i')
    term:lua('check_dates()')
    term:press('<C-n>')
    term:wait(function()
      return probe().index == 2
    end, 'selection did not move')
    term:type(string.rep('x', 120))
    term:wait(function()
      return #probe().query == 120
    end, 'input burst was lost')
    if backend == 'builtin' then
      test.eq('No matching workspaces', probe().first)
    else
      test.eq(0, probe().count)
    end
    test.eq(dir .. '/alpha', term:eval('getcwd()'))
    term:press('<C-u>')
    term:type('bta-trgt-wrkspc')
    term:wait(function()
      local state = probe()
      return state.query == 'bta-trgt-wrkspc' and state.count == 1
    end, 'fuzzy query did not narrow the list')
    if backend == 'builtin' then
      test.contains(probe().first, '/beta')
      term:wait_text('beta')
    end
    term:resize(42, 18)
    term:wait(function()
      return term:eval('&columns') == 42 and probe().width <= 42
    end, 'picker did not resize')
    term:wait_mode('i')
    term:lua('check_dates()')
    term:press('<CR>')
    term:wait(function()
      return probe().restored
    end, 'selection was not restored')
    clean(term)
    test.eq(dir .. '/beta', term:eval('getcwd()'))
    test.eq(2, term:eval('tabpagenr("$")'))
    test.eq(dir .. '/beta/two.txt', term:eval('expand("%:p")'))
    term:press('<F6>')
    term:wait_mode('i')
    term:press('<Esc>')
    clean(term)
    test.eq(dir .. '/beta', term:eval('getcwd()'))
    term:command('WorkspaceTools search alpha')
    term:wait_mode('i')
    term:press('<Esc>')
    clean(term)
  end)
end
test.run()

local test = require('base_tools.test')

test.it('renders search results and restores the selected workspace', function(t)
  vim.opt.rtp:prepend(vim.fn.getcwd())
  vim.opt.rtp:append(vim.fn.getcwd() .. '/../selection-tools.nvim')
  vim.o.columns, vim.o.lines = 220, 60
  local api = vim.api
  local selection = require('selection_tools')
  selection.setup({
    layout = { width = 0.95 },
    select = { layout = { width = 0.95, min_width = 200, max_width = 220 } },
    matcher = { backend = 'native' },
    component_defaults = { path = { hl = 'Special' }, time = { hl = 'String' } },
  })
  local function ready(p)
    test.wait(function()
      return not p.loading and not p.matching
    end, { timeout = 5000, interval = 5, message = 'picker did not settle' })
    assert(not p.error, p.error)
  end
  local function spans(p, group)
    local result = {}
    for _, mark in ipairs(api.nvim_buf_get_extmarks(p.list_buf, -1, 0, -1, { details = true })) do
      if mark[4].hl_group == group then
        local line = api.nvim_buf_get_lines(p.list_buf, mark[2], mark[2] + 1, false)[1]
        result[#result + 1] = line:sub(mark[3] + 1, mark[4].end_col)
      end
    end
    return table.concat(result)
  end
  local workspace = require('workspace_tools')
  local directory = t:tempdir()
  vim.fn.mkdir(directory .. '/中文 project', 'p')
  directory = assert(vim.uv.fs_realpath(directory))
  vim.fn.writefile({ 'original' }, directory .. '/中文 project/file.txt')
  workspace.setup({ directory = directory .. '/store', auto_save = false, picker = 'selection' })
  api.nvim_set_current_dir(directory .. '/中文 project')
  vim.cmd.edit(vim.fn.fnameescape(directory .. '/中文 project/file.txt'))
  local saved = assert(workspace.save({ name = 'needle workspace' }))
  local p = assert(workspace.search())
  ready(p)
  assert(spans(p, 'Special'):find('中文 project', 1, true))
  local date = os.date('%Y-%m-%d %H:%M', p:current().last_used_at)
  assert(spans(p, 'String') == date)
  p:set_query(date)
  assert(#p.matches == 1 and spans(p, 'SelectionToolsMatch') == date)
  p:set_query('needle')
  assert(#p.matches == 1 and spans(p, 'SelectionToolsMatch') == 'needle')
  p:confirm()
  assert(workspace.status().active.id == saved.id)
  vim.cmd('enew!')
  -- Force the name and path to compete with the status column for space.
  api.nvim_set_current_dir(directory)
  assert(workspace.save({ name = string.rep('long name ', 24) }))
  api.nvim_set_current_dir(vim.fn.fnamemodify(directory, ':h'))
  assert(vim.fn.rename(directory .. '/中文 project', directory .. '/moved') == 0)
  p = assert(workspace.search())
  ready(p)
  local rows = table.concat(api.nvim_buf_get_lines(p.list_buf, 0, -1, false), '\n')
  assert(rows:find('[missing]', 1, true), rows)
  assert(spans(p, 'Special'):find('中文 project', 1, true), rows)
  p.opts.layout.min_width = 1
  for _, width in ipairs({ 100, 80 }) do
    p.opts.layout.width = width
    p:resize()
    local path = spans(p, 'Special')
    assert(vim.fn.strwidth(path) == 2 * math.floor(width * 0.3), path)
    assert(spans(p, 'SelectionToolsText'):find('[missing]', 1, true))
  end
  p:close()
  assert(not package.loaded.python_tools, 'Workspace search must not load Python tools')
end)

test.run()

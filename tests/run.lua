local test = dofile(vim.fs.dirname(arg[0]) .. '/bootstrap.lua')

test.run({
  fixtures = {
    ['selection-tools.nvim'] = 'Jacky-Lzx/selection-tools.nvim',
    ['task-tools.nvim'] = 'Jacky-Lzx/task-tools.nvim',
  },
  requires = {
    ['integration/selection'] = { 'selection-tools.nvim' },
    ['integration/tasks'] = { 'task-tools.nvim' },
  },
  optional = { ['tui/picker'] = { 'selection-tools.nvim' } },
})

local test = dofile(vim.fs.dirname(arg[0]) .. '/bootstrap.lua')

test.run({
  fixtures = { ['selection-tools.nvim'] = 'Jacky-Lzx/selection-tools.nvim' },
  optional = { ['tui/picker'] = { 'selection-tools.nvim' } },
})

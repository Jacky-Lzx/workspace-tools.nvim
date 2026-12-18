local root = vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(arg[0], ':p')))
local fixtures = dofile(root .. '/tests/fixtures.lua')
local runner = fixtures['base-tools.nvim']
local base = vim.fs.normalize(vim.fn.fnamemodify(runner.path or vim.fs.dirname(root) .. '/base-tools.nvim', ':p'))

-- Bootstrap only the runner on a fresh checkout. It installs the remaining pins.
if arg[1] == 'fixtures' and not vim.uv.fs_lstat(base) then
  local stage = assert(vim.uv.fs_mkdtemp(base .. '.tmp-XXXXXX'))
  local function git(...)
    local result = vim.system({ 'git', '-C', stage, ... }, { text = true }):wait(60000)
    assert(result.code == 0, result.stderr)
  end
  local ok, err = pcall(function()
    git('init', '-q')
    git('fetch', '--depth=1', 'https://github.com/' .. runner.repository .. '.git', runner.revision)
    git('checkout', '--detach', runner.revision)
    assert(not vim.uv.fs_lstat(base), 'Refusing to replace ' .. base)
    assert(vim.uv.fs_rename(stage, base))
  end)
  if not ok then
    vim.fn.delete(stage, 'rf')
    error(err, 0)
  end
end
assert(
  vim.uv.fs_stat(base .. '/lua/base_tools/test/runner.lua'),
  'Missing Lua test runner. Run nvim -l tests/run.lua fixtures'
)
vim.opt.rtp:prepend(base)
require('base_tools.test.runner').run({
  root = root,
  paths = { base },
  fixtures = fixtures,
  requires = {
    ['integration/selection'] = { 'selection-tools.nvim' },
    ['integration/tasks'] = { 'task-tools.nvim' },
  },
})

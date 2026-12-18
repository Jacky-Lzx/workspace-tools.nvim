local root = vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(arg[0], ':p')))

local fixtures = dofile(root .. '/tests/fixtures.lua')
local runner = fixtures['base-tools.nvim']
if type(runner) == 'string' then
  runner = { repository = runner }
  fixtures['base-tools.nvim'] = runner
end
local remote = vim.tbl_contains(arg, '--remote')
assert(
  not remote or (not vim.tbl_contains(arg, '--locked') and not vim.tbl_contains(arg, 'fixtures')),
  '--remote cannot be combined with --locked or fixtures'
)
local dir
if remote then
  dir = assert(vim.uv.fs_mkdtemp(vim.uv.os_tmpdir() .. '/workspace-deps-XXXXXX'))
  print('Remote dependencies: ' .. dir)
else
  runner.path = vim.env.BASE_TOOLS_PATH or runner.path
end
local base = dir and dir .. '/base-tools.nvim'
  or vim.fs.normalize(vim.fn.fnamemodify(runner.path or vim.fs.dirname(root) .. '/base-tools.nvim', ':p'))

-- Obtain the runner first, including on CI with no sibling checkouts.
if (remote or arg[1] == 'fixtures') and not vim.uv.fs_lstat(base) then
  assert(not runner.revision or (#runner.revision == 40 and runner.revision:match('^%x+$')), 'Invalid runner SHA')
  local stage = assert(vim.uv.fs_mkdtemp(base .. '.tmp-XXXXXX'))
  local function git(...)
    local result = vim
      .system({ 'git', '-C', stage, ... }, { text = true, env = { GIT_TERMINAL_PROMPT = '0' } })
      :wait(60000)
    assert(result.code == 0, result.stderr)
    return vim.trim(result.stdout)
  end
  local ok, err = pcall(function()
    git('init', '-q')
    git('fetch', '--depth=1', 'https://github.com/' .. runner.repository .. '.git', runner.revision or 'HEAD')
    git('checkout', '--detach', 'FETCH_HEAD')
    local sha = git('rev-parse', 'HEAD')
    assert(not runner.revision or sha == runner.revision, 'Unexpected runner revision')
    assert(
      vim.uv.fs_stat(stage .. '/lua/base_tools/test/runner.lua'),
      'base-tools.nvim ' .. sha .. ' lacks the Lua test runner'
    )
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
  'Missing base-tools runner. Use --remote or install the sibling checkout.'
)
vim.opt.rtp:prepend(base)
require('base_tools.test.runner').run({
  root = root,
  remote_dir = dir,
  dependencies = { 'base-tools.nvim' },
  fixtures = fixtures,
  requires = {
    ['integration/selection'] = { 'selection-tools.nvim' },
    ['integration/tasks'] = { 'task-tools.nvim' },
  },
  optional = { ['tui/picker'] = { 'selection-tools.nvim' } },
})
if dir and not vim.tbl_contains(arg, '--keep') then
  assert(vim.fn.delete(dir, 'rf') == 0, 'Could not remove ' .. dir)
end

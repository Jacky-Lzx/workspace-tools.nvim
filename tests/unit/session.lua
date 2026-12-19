local test = require('base_tools.test')
local helpers = dofile('tests/helpers.lua')
local workspace = require('workspace_tools')
local store = require('workspace_tools.store')

test.it('restores tabs, splits, folds and cursor and removes foreign buffers', function(t)
  local project = helpers.workspace(t)
  local a = project.cwd
  helpers.edit('one.txt', { 'one', 'two', 'three', 'four', 'five' })
  vim.fn.writefile({ 'other' }, 'two.txt')
  vim.wo.foldmethod = 'manual'
  vim.cmd('2,4fold')
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  vim.cmd.vsplit(vim.fn.fnameescape(a .. '/two.txt'))
  vim.cmd('tabnew ' .. vim.fn.fnameescape(a .. '/one.txt'))
  local options = vim.o.sessionoptions
  local saved = assert(workspace.save())
  assert(saved.name == '' and #saved.files == 2 and rawget(saved, 'session') == nil)
  assert(vim.o.sessionoptions == options, 'save mutated global sessionoptions')
  assert(store.read(saved.id).session:find('tabnew', 1, true))
  assert(vim.fn.getfperm(store.path(saved.id)) == 'rw-------', 'bundle is not private')
  vim.cmd('silent! tabonly | silent! only')
  vim.api.nvim_set_current_dir(project.root)
  local foreign = helpers.edit('foreign.txt')
  assert(workspace.restore(saved))
  assert(store.normalize(vim.fn.getcwd()) == store.normalize(a))
  assert(#vim.api.nvim_list_tabpages() == 2)
  assert(#vim.api.nvim_tabpage_list_wins(vim.api.nvim_list_tabpages()[1]) == 2)
  assert(not vim.api.nvim_buf_is_valid(foreign), 'old workspace file leaked')
  local found_view = false
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(vim.api.nvim_list_tabpages()[1])) do
    if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win)) == a .. '/one.txt' then
      vim.api.nvim_win_call(win, function()
        assert(vim.fn.foldclosed(2) == 2, 'manual fold not restored')
        assert(vim.api.nvim_win_get_cursor(win)[1] == 5, 'cursor not restored')
        found_view = true
      end)
    end
  end
  assert(found_view)
end)

test.it('reads metadata without loading a session script', function(t)
  helpers.workspace(t)
  helpers.edit('one.txt')
  local saved = assert(workspace.save())
  local listed = assert(store.read_metadata(saved.id))
  assert(rawget(listed, 'session') == nil, 'metadata must not carry the session script')
  assert(vim.deep_equal(listed, saved), 'stored metadata differs from the saved metadata')
end)

test.it('protects modified text and unblocks after successful restore', function(t)
  helpers.workspace(t)
  helpers.edit('one.txt')
  local saved = assert(workspace.save())
  vim.cmd('tabnew one.txt')
  vim.api.nvim_buf_set_lines(0, 0, 1, false, { 'unsaved' })
  local before_tabs, before_cwd = #vim.api.nvim_list_tabpages(), vim.fn.getcwd()
  local entry, err = workspace.restore(saved)
  assert(not entry and err and err:find('modified buffers', 1, true))
  assert(vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] == 'unsaved')
  assert(#vim.api.nvim_list_tabpages() == before_tabs and vim.fn.getcwd() == before_cwd)
  assert(workspace.status().blocked)
  vim.cmd('edit!')
  assert(workspace.restore(saved.id))
  assert(not workspace.status().blocked)
end)

test.it('retains named workspaces and searches in recency order', function(t)
  helpers.workspace(t)
  helpers.edit('one.txt')
  local saved = assert(workspace.save())
  local named = assert(workspace.save({ name = 'Review / 中文 | tab' }))
  assert(named.id ~= saved.id and #workspace.list() == 2)
  test.eq(named.id, assert(workspace.save()).id, 'active named workspace not retained')
  assert(workspace.list({ query = 'Rv中文' })[1].id == named.id, 'fuzzy search failed')
  assert(#workspace.list({ query = 'does-not-exist' }) == 0)
  assert(#workspace.list({ limit = 1 }) == 1)
  test.eq(named.id, assert(workspace.restore('Review / 中文 | tab')).id)
  assert(workspace.list()[1].id == named.id, 'sub-second recency ordering is incorrect')
  test.eq(named.id, assert(workspace.last()).id)
end)

test.it('canonicalizes symlinks and preserves literal path characters', function(t)
  local project = helpers.workspace(t)
  local a = project.cwd
  helpers.edit('one.txt')
  local saved = assert(workspace.save())
  local temp = project.root
  local link = temp .. '/alias'
  assert(vim.uv.fs_symlink(a, link, { dir = true }))
  assert(store.normalize(link .. '/missing') == link .. '/missing')
  vim.api.nvim_set_current_dir(link)
  test.eq(saved.id, assert(workspace.save({ name = '' })).id)
  assert(store.normalize(a .. '/') == store.normalize(a))
  assert(store.normalize(temp .. '/literal$HOME') == temp .. '/literal$HOME')
end)

test.it('excludes buffers with configured filetypes', function(t)
  helpers.workspace(t, { close_filetypes_on_save = { 'disposable' } })
  helpers.edit('one.txt')
  vim.cmd('new')
  local transient = vim.api.nvim_get_current_buf()
  vim.bo[transient].filetype = 'disposable'
  vim.bo[transient].buftype = 'nofile'
  assert(workspace.save())
  assert(not vim.api.nvim_buf_is_valid(transient))
end)

test.it('preserves a prior session when a hook cancels saving', function(t)
  local project = helpers.workspace(t)
  helpers.edit('one.txt')
  local saved = assert(workspace.save())
  local original = store.read(saved.id).session
  workspace.setup({
    directory = project.directory,
    auto_save = false,
    hooks = {
      pre_save = {
        function()
          return false
        end,
      },
    },
  })
  local entry, err = workspace.save()
  assert(not entry and err and err:find('cancelled', 1, true))
  assert(store.read(saved.id).session == original)
end)

test.it('restores sessionoptions and the previous bundle after capture failure', function(t)
  local project = helpers.workspace(t)
  local options = vim.o.sessionoptions
  helpers.edit('one.txt')
  local saved = assert(workspace.save())
  local original = store.read(saved.id).session
  workspace.setup({ directory = project.directory, auto_save = false, sessionoptions = 'invalid' })
  local entry, err = workspace.save({ name = '' })
  assert(not entry and err)
  assert(vim.o.sessionoptions == options)
  assert(store.read(saved.id).session == original)
end)

test.it('reports missing project directories in history', function(t)
  local project = helpers.workspace(t)
  local missing = assert(workspace.save({ name = 'gone' }))
  vim.api.nvim_set_current_dir(project.root)
  assert(vim.fn.delete(project.cwd, 'rf') == 0)
  local entry, err = workspace.restore(missing.id)
  assert(not entry and err and err:find('no longer exists', 1, true))
  assert(workspace.list({ query = 'gone' })[1].missing)
end)

test.it('restores window and tab local directories', function(t)
  local project = helpers.workspace(t)
  local a = project.cwd
  helpers.edit('one.txt')
  vim.fn.writefile({ 'two' }, 'two.txt')
  vim.fn.mkdir(a .. '/window-local', 'p')
  vim.fn.mkdir(a .. '/tab-local', 'p')
  vim.cmd.vsplit(vim.fn.fnameescape(a .. '/two.txt'))
  vim.cmd('lcd ' .. vim.fn.fnameescape(a .. '/window-local'))
  vim.cmd('tabnew ' .. vim.fn.fnameescape(a .. '/one.txt'))
  vim.cmd('tcd ' .. vim.fn.fnameescape(a .. '/tab-local'))
  local scoped = assert(workspace.save({ name = 'scopes' }))
  vim.cmd('tabonly | only')
  vim.api.nvim_set_current_dir(a)
  assert(workspace.restore(scoped))
  assert(vim.fn.getcwd() == a .. '/tab-local' and vim.fn.haslocaldir(-1, 0) == 1)
  local local_window = false
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(vim.api.nvim_list_tabpages()[1])) do
    if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win)) == a .. '/two.txt' then
      assert(vim.fn.haslocaldir(win, 1) == 1)
      assert(vim.fn.getcwd(win, 1) == a .. '/window-local', vim.fn.getcwd(win, 1))
      local_window = true
    end
  end
  assert(local_window, 'window local directory not restored')
end)

test.it('delivers the operation reason and entry to each manual hook', function(t)
  local calls = {}
  helpers.workspace(t, {
    hooks = {
      pre_save = {
        function(entry, ctx)
          assert(entry.id and entry.cwd and entry.files)
          assert(ctx.reason == 'manual_save')
          calls[#calls + 1] = 'pre_save'
        end,
      },
      post_restore = {
        function(entry, ctx)
          calls[#calls + 1] = 'post_restore'
          assert(ctx.reason == 'manual_restore')
          assert(store.normalize(vim.fn.getcwd()) == entry.cwd)
        end,
      },
      post_delete = {
        function(_, ctx)
          calls[#calls + 1] = 'post_delete'
          assert(ctx.reason == 'manual_delete')
        end,
      },
    },
  })
  helpers.edit('one.txt')
  local saved = assert(workspace.save())
  assert(workspace.restore(saved))
  assert(workspace.delete(saved))
  test.eq({ 'pre_save', 'post_restore', 'post_delete' }, calls)
end)

test.run()

local test = require('base_tools.test')

test.it('saves and restores native sessions and handles damaged records', function(t)
  local file = require('base_tools.file')
  local root = vim.fn.getcwd()
  vim.opt.rtp:prepend(root)
  local workspace = require('workspace_tools')
  local store = require('workspace_tools.store')
  local temp = store.normalize(assert(vim.env.WORKSPACE_TEST_DIR))
  local a, b = temp .. '/project A 中文', temp .. '/project-B'
  vim.fn.mkdir(a, 'p')
  vim.fn.mkdir(b, 'p')
  vim.fn.writefile({ 'one', 'two', 'three', 'four', 'five' }, a .. '/one.txt')
  vim.fn.writefile({ 'other' }, a .. '/two.txt')
  vim.fn.writefile({ 'foreign' }, b .. '/other.txt')
  vim.api.nvim_set_current_dir(a)
  local calls = {}
  workspace.setup({
    directory = temp .. '/state with spaces',
    auto_save = false,
    picker = 'builtin',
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
  local function must(entry, err)
    assert(entry, err)
    return entry
  end

  -- Temporary files of dead processes are removed; those of live processes stay.
  store.prepare()
  local job = vim.fn.jobstart({ 'sh', '-c', 'exit 0' })
  local dead_pid = vim.fn.jobpid(job)
  vim.fn.jobwait({ job })
  local stale = store.directory() .. '/.tmp-' .. dead_pid .. '-1.vim'
  local live = store.directory() .. '/.tmp-' .. vim.fn.getpid() .. '-1.vim'
  vim.fn.writefile({ '' }, stale)
  vim.fn.writefile({ '' }, live)
  local tag = '.tmp-' .. dead_pid .. '-1'
  local target = store.path(string.rep('f', 64))
  local unrelated = store.directory() .. '/unrelated.json' .. tag
  for _, path in ipairs({
    target .. tag,
    store.diagnostic_path() .. tag,
    store.sidecar(string.rep('f', 64), 'tasks') .. tag,
    unrelated,
  }) do
    vim.fn.writefile({ '' }, path)
  end
  local kill = vim.uv.kill
  vim.uv.kill = function()
    return nil, 'permission denied', 'EPERM'
  end
  local removed = store.clean_temporaries()
  vim.uv.kill = kill
  assert(removed == 0, 'inconclusive probes must preserve temporary files')
  assert(store.clean_temporaries() == 4, 'a stale temporary file was not removed')
  assert(vim.fn.filereadable(stale) == 0, 'a stale temporary file survived')
  assert(vim.fn.filereadable(live) == 1, 'a live temporary file was removed')
  assert(vim.fn.filereadable(unrelated) == 1)
  vim.fn.delete(unrelated)
  vim.fn.delete(live)
  -- A failed exclusive create must not remove another writer's script.
  local collision = store.directory() .. '/existing.vim'
  assert(file.write_exclusive(collision, 'preserve'))
  local temporary_path = file.temporary_path
  file.temporary_path = function()
    return collision
  end
  local ok = pcall(require('workspace_tools.session').capture, {})
  file.temporary_path = temporary_path
  assert(not ok and file.read_all(collision) == 'preserve')
  vim.fn.delete(collision)

  local function notification(command)
    local notify = t:stub(vim, 'notify')
    vim.cmd(command)
    notify:restore()
    test.eq(1, notify:count(), 'expected one notification for ' .. command)
    local args = notify.calls[1]
    return { message = args[1], level = args[2], opts = args[3] }
  end

  -- Missing records are actionable warnings without Lua source paths or line numbers.
  for _, command in ipairs({
    'WorkspaceTools restore',
    'WorkspaceTools restore missing name',
    'WorkspaceTools delete',
    'WorkspaceTools delete! missing name',
    'WorkspaceTools last',
    'WorkspaceTools info',
  }) do
    local result = notification(command)
    assert(result.level == vim.log.levels.WARN, command .. ' should warn')
    assert(result.opts.title == 'workspace-tools' and result.opts.markdown == true)
    local body = result.opts.body
    assert(result.opts.source == 'workspace-tools.nvim')
    assert(result.message == 'workspace-tools.nvim: ' .. body, 'native message should identify its source')
    assert(body:find('No saved workspace', 1, true))
    assert(body:find(':Workspace', 1, true), 'missing action hint')
    assert(not body:find('.lua:', 1, true), 'Lua source location leaked')
    if command ~= 'WorkspaceTools last' then
      assert(body:find(require('workspace_tools.notify').code(a), 1, true), 'missing highlighted directory')
    end
    if command:find('missing name', 1, true) then
      assert(body:find('missing name', 1, true), 'missing workspace name')
    end
  end
  assert(
    notification('WorkspaceTools restore').opts.body:find('`:WorkspaceTools save`', 1, true),
    'command should use Markdown code'
  )
  local info = notification('WorkspaceTools info_all')
  assert(info.level == vim.log.levels.INFO)
  assert(info.opts.title == 'workspace-tools.nvim' and info.opts.source == 'workspace-tools.nvim')
  assert(info.opts.filetype == 'lua' and info.opts.body:find('state = {', 1, true))
  assert(info.message == 'workspace-tools.nvim: ' .. info.opts.body)
  local absent, message, level = workspace.restore({ id = store.id(a, 'deleted') })
  assert(not absent and level == vim.log.levels.WARN and message and message:find('with ID', 1, true))

  -- An ID-shaped target that matches nothing is reported as an ID, not as a name.
  local absent_id, id_message, id_level = workspace.restore(string.rep('f', 64))
  assert(not absent_id and id_level == vim.log.levels.WARN)
  assert(id_message and id_message:find('with ID or name', 1, true), id_message)

  vim.cmd.edit(vim.fn.fnameescape(a .. '/one.txt'))
  vim.wo.foldmethod = 'manual'
  vim.cmd('2,4fold')
  vim.api.nvim_win_set_cursor(0, { 5, 0 })
  vim.cmd.vsplit(vim.fn.fnameescape(a .. '/two.txt'))
  vim.cmd('tabnew ' .. vim.fn.fnameescape(a .. '/one.txt'))
  local options = vim.o.sessionoptions
  local saved = must(workspace.save())
  assert(saved.name == '' and #saved.files == 2 and not saved.session)

  -- History reads stored metadata without decoding the session script.
  local listed = assert(store.read_metadata(saved.id))
  assert(rawget(listed, 'session') == nil, 'metadata must not carry the session script')
  assert(vim.deep_equal(listed, saved), 'stored metadata differs from the saved metadata')
  assert(vim.o.sessionoptions == options, 'save mutated global sessionoptions')
  assert(store.read(saved.id).session:find('tabnew', 1, true))
  assert(vim.fn.getfperm(store.path(saved.id)) == 'rw-------', 'bundle is not private')

  -- A failed replacement raises instead of publishing a partial bundle.
  local current = assert(store.read(saved.id))
  current.updated_at = current.updated_at + 1
  local atomic = require('base_tools.file').write_atomic
  require('base_tools.file').write_atomic = function()
    return nil, 'disk full', 'ENOSPC'
  end
  local written, write_err = pcall(store.write, current)
  require('base_tools.file').write_atomic = atomic
  assert(not written and tostring(write_err):find('disk full', 1, true), 'write failure must surface')
  assert(store.read(saved.id).updated_at == saved.updated_at, 'failed write replaced the bundle')
  assert(#calls == 1 and calls[1] == 'pre_save')

  -- Clean workspace switch restores real split/tab/view state and removes old hidden files.
  vim.cmd('tabonly | only')
  vim.api.nvim_set_current_dir(b)
  vim.cmd.edit(vim.fn.fnameescape(b .. '/other.txt'))
  local foreign = vim.api.nvim_get_current_buf()
  must(workspace.restore(saved))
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
  assert(calls[#calls] == 'post_restore')

  -- Refusal leaves modified text, cwd and tabs untouched, and prevents exit overwrite.
  vim.api.nvim_buf_set_lines(0, 0, 1, false, { 'unsaved' })
  local before_tabs, before_cwd = #vim.api.nvim_list_tabpages(), vim.fn.getcwd()
  local entry, err = workspace.restore(saved)
  assert(not entry and err and err:find('modified buffers', 1, true))
  assert(vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] == 'unsaved')
  assert(#vim.api.nvim_list_tabpages() == before_tabs and vim.fn.getcwd() == before_cwd)
  assert(workspace.status().blocked)
  vim.cmd('edit!')
  must(workspace.restore(saved.id))
  assert(not workspace.status().blocked)

  local named = must(workspace.save({ name = 'Review / 中文 | tab' }))
  assert(named.id ~= saved.id and #workspace.list() == 2)
  assert(must(workspace.save()).id == named.id, 'active named workspace not retained')
  assert(workspace.list({ query = 'Rv中文' })[1].id == named.id, 'fuzzy search failed')
  assert(#workspace.list({ query = 'does-not-exist' }) == 0)
  assert(#workspace.list({ limit = 1 }) == 1)
  assert(must(workspace.restore('Review / 中文 | tab')).id == named.id)
  assert(workspace.list()[1].id == named.id, 'sub-second recency ordering is incorrect')
  assert(must(workspace.last()).id == named.id)

  -- Canonical symlink identity and arbitrary path/name characters never become commands.
  local link = temp .. '/alias'
  assert(vim.uv.fs_symlink(a, link, { dir = true }))
  assert(store.normalize(link .. '/missing') == link .. '/missing')
  vim.api.nvim_set_current_dir(link)
  assert(must(workspace.save({ name = '' })).id == saved.id)
  assert(store.normalize(a .. '/') == store.normalize(a))
  assert(store.normalize(temp .. '/literal$HOME') == temp .. '/literal$HOME')

  -- Disposable task/checkhealth UI is excluded as in the user's current config.
  vim.cmd('new')
  local transient = vim.api.nvim_get_current_buf()
  vim.bo[transient].filetype = 'tasktoolsoutput'
  vim.bo[transient].buftype = 'nofile'
  must(workspace.save())
  assert(not vim.api.nvim_buf_is_valid(transient))

  -- Hook cancellation never replaces the last known-good bundle.
  local original = store.read(saved.id).session
  workspace.setup({
    directory = temp .. '/state with spaces',
    auto_save = false,
    hooks = {
      pre_save = {
        function()
          return false
        end,
      },
    },
  })
  entry, err = workspace.save()
  assert(not entry and err and err:find('cancelled', 1, true))
  assert(store.read(saved.id).session == original)
  workspace.setup({ directory = temp .. '/state with spaces', auto_save = false })

  -- A capture failure and an interrupted replacement preserve the previous record.
  workspace.setup({ directory = temp .. '/state with spaces', auto_save = false, sessionoptions = 'invalid' })
  entry, err = workspace.save({ name = '' })
  assert(not entry and err)
  assert(vim.o.sessionoptions == options)
  assert(store.read(saved.id).session == original)
  workspace.setup({ directory = temp .. '/state with spaces', auto_save = false })
  local rename = vim.uv.fs_rename
  vim.uv.fs_rename = function()
    return nil, 'simulated rename failure'
  end
  entry, err = workspace.save({ name = '' })
  vim.uv.fs_rename = rename
  assert(not entry and err and err:find('simulated rename failure', 1, true))
  assert(store.read(saved.id).session == original)

  -- One malformed record must not hide valid history; failed loads block auto-save.
  local broken = {
    version = 1,
    id = store.id(a, 'broken'),
    cwd = a,
    name = 'broken',
    created_at = 1,
    updated_at = 1,
    accessed_at = 1,
    files = {},
    session = 'this is invalid vimscript\n',
  }
  store.write(broken)
  assert(
    notification('WorkspaceTools restore broken').level == vim.log.levels.ERROR,
    'invalid sessions must still error'
  )
  entry, err = workspace.restore(broken.id)
  assert(not entry and err and workspace.status().blocked)
  assert(vim.g.SessionLoad == nil)
  local bad_id = string.rep('a', 64)
  assert(file.write_exclusive(store.path(bad_id), '{broken'))
  local list, errors = workspace.list()
  assert(#list == 3 and #errors == 1)

  -- An unknown bundle version is reported as unsupported rather than as corruption.
  local future_id = string.rep('b', 64)
  assert(file.write_json_atomic(store.path(future_id), {
    version = 2,
    id = future_id,
    cwd = a,
    name = 'future',
    files = {},
    session = '',
    session_encoding = 'base64',
    created_at = 1,
    updated_at = 1,
    accessed_at = 1,
  }))
  list, errors = workspace.list()
  assert(#list == 3 and #errors == 2, vim.inspect(errors))
  local unsupported = false
  for _, err in ipairs(errors) do
    unsupported = unsupported or err:find('unsupported workspace bundle version 2', 1, true) ~= nil
  end
  assert(unsupported, vim.inspect(errors))
  must(workspace.restore(saved))

  local missing = {
    version = 1,
    id = store.id(b, 'gone'),
    cwd = b,
    name = 'gone',
    created_at = 1,
    updated_at = 1,
    accessed_at = 1,
    files = {},
    session = '',
  }
  store.write(missing)
  vim.fn.delete(b, 'rf')
  entry, err = workspace.restore(missing.id)
  assert(not entry and err and err:find('no longer exists', 1, true))
  assert(workspace.list({ query = 'gone' })[1].missing)

  -- Commands keep multiword names intact and complete them as a single argument.
  vim.cmd('WorkspaceTools save command  name')
  local command_id = store.id(store.normalize(a), 'command  name')
  assert(store.read(command_id))
  local completed = vim.fn.getcompletion('WorkspaceTools restore comm', 'cmdline')
  assert(vim.deep_equal(completed, { [[command\ \ name]] }), vim.inspect(completed))
  vim.cmd('WorkspaceTools restore ' .. completed[1])
  assert(workspace.status().active.id == command_id)

  local origin = vim.api.nvim_get_current_win()
  vim.cmd('WorkspaceTools delete command  name')
  local dialog = vim.api.nvim_get_current_win()
  assert(dialog ~= origin and store.read(command_id), 'delete must wait for confirmation')
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  assert(text:find('Delete workspace command  name?', 1, true) and text:match('Delete %(y%)%s+Cancel %(n%)'))
  assert(vim.fn.maparg('<CR>', 'n', false, true).callback)()
  assert(store.read(command_id))
  assert(not vim.api.nvim_win_is_valid(dialog) and vim.api.nvim_get_current_win() == origin)
  vim.cmd('WorkspaceTools delete! command  name')
  assert(not store.read(command_id))
  assert(workspace.status().stopped)
  vim.cmd('WorkspaceTools start')
  assert(not workspace.status().stopped)
  vim.cmd('WorkspaceTools stop')
  assert(workspace.status().stopped)
  local sidecar, other_sidecar = store.sidecar(named.id, 'tasks'), store.sidecar(saved.id, 'tasks')
  vim.fn.writefile({ '{}' }, sidecar)
  vim.fn.writefile({ '{}' }, other_sidecar)
  must(workspace.delete(named.id))
  assert(not store.read(named.id))
  assert(vim.fn.filereadable(sidecar) == 0, 'delete left a sidecar behind')
  assert(vim.fn.filereadable(other_sidecar) == 1, 'delete removed another workspace sidecar')
  assert(#vim.fn.glob(store.directory() .. '/.tmp-*', false, true) == 0, 'temporary file leaked')
  assert(#vim.fn.glob(store.directory() .. '/*.json.tmp-*', false, true) == 0, 'temporary file leaked')

  -- Window and tab local directories survive, without changing the caller's global options.
  vim.cmd('tabonly | only')
  vim.api.nvim_set_current_dir(a)
  vim.cmd.edit(vim.fn.fnameescape(a .. '/one.txt'))
  vim.fn.mkdir(a .. '/window-local', 'p')
  vim.fn.mkdir(a .. '/tab-local', 'p')
  vim.cmd.vsplit(vim.fn.fnameescape(a .. '/two.txt'))
  vim.cmd('lcd ' .. vim.fn.fnameescape(a .. '/window-local'))
  vim.cmd('tabnew ' .. vim.fn.fnameescape(a .. '/one.txt'))
  vim.cmd('tcd ' .. vim.fn.fnameescape(a .. '/tab-local'))
  local scoped = must(workspace.save({ name = 'scopes' }))
  vim.cmd('tabonly | only')
  vim.api.nvim_set_current_dir(a)
  must(workspace.restore(scoped))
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

  -- If the input float fails to open, its already-open results float is released.
  local float = require('base_tools.float')
  local open_float = float.open
  local results_window, results_buffer
  float.open = function(opts)
    if opts.enter then
      error('input float failed')
    end
    local result = open_float(opts)
    results_window, results_buffer = result.win, result.buf
    return result
  end
  local picker_ok, picker_err = pcall(workspace.search, { picker = 'builtin' })
  float.open = open_float
  assert(not picker_ok and picker_err and picker_err:find('input float failed', 1, true), picker_err)
  assert(results_window and not vim.api.nvim_win_is_valid(results_window), 'results window leaked')
  assert(results_buffer and not vim.api.nvim_buf_is_valid(results_buffer), 'results buffer leaked')

  workspace.disable()
end)

test.run()

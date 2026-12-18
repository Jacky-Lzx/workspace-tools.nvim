local test = require('base_tools.test')

test.it('restores task definitions without spawning jobs', function(t)
  local root = vim.fn.getcwd()
  vim.opt.rtp:prepend(root)
  vim.opt.rtp:append(root .. '/../task-tools.nvim')
  local directory = t:tempdir()
  t:chdir(directory)
  t:edit(t:write_file(directory .. '/one.txt', { 'fixture' }))
  local tasks = require('task_tools')
  tasks.setup({ open = false })
  local workspace = require('workspace_tools')
  local function sidecar(entry)
    return directory .. '/' .. entry.id .. '.tasks.json'
  end
  workspace.setup({
    directory = directory .. '/store',
    auto_save = false,
    hooks = {
      pre_save = {
        function(entry)
          tasks.save(sidecar(entry))
        end,
      },
      post_restore = {
        function(entry)
          tasks.load(sidecar(entry))
        end,
      },
      post_delete = {
        function(entry)
          vim.fn.delete(sidecar(entry))
        end,
      },
    },
  })
  local id = assert(tasks.run({ name = 'build fixture', cmd = { 'sh', '-c', 'printf task-done' }, cwd = directory }))
  test.wait(function()
    return tasks.get(id).status == 'success'
  end, { timeout = 2000, message = 'task did not finish' })
  local entry, err = workspace.save({ name = 'tasks fixture' })
  assert(entry, err)
  assert(vim.fn.filereadable(sidecar(entry)) == 1)
  assert(tasks.remove(id))
  assert(#tasks.list() == 0)
  local restored, failure = workspace.restore(entry)
  assert(restored, failure)
  assert(#tasks.list() == 0, 'restoring workspace started a task')
  local definitions = require('task_tools.session').definitions()
  assert(#definitions == 1 and definitions[1].name == 'build fixture')
  assert(workspace.delete(entry))
  assert(vim.fn.filereadable(sidecar(entry)) == 0)
  assert(not package.loaded['features.tasks'], 'workspace-tools loaded a personal config module')
end)

test.run()

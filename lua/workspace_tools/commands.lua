local registry = require('base_tools.user_command').new()
local context = require('workspace_tools.context')
local notify = require('workspace_tools.notify')
local M = {}

local function api()
  return require('workspace_tools')
end

local function notify_result(entry, err, level)
  if not entry then
    notify.send(err, level)
  end
end

local function workspace_names()
  local cwd = require('workspace_tools.store').normalize(vim.fn.getcwd())
  local names = {}
  for _, entry in ipairs(api().list()) do
    if entry.cwd == cwd and entry.name ~= '' then
      names[#names + 1] = entry.name
    end
  end
  return names
end

local function delete_workspace(target)
  -- Resolve the exact ID before displaying an asynchronous confirmation.
  local store = require('workspace_tools.store')
  local cwd = store.normalize(vim.fn.getcwd())
  local active = api().status().active
  local name = target or (active and active.cwd == cwd and active.name) or ''
  local id = #name == 64 and name:match('^[a-f0-9]+$') and name or store.id(cwd, name)
  local ok, entry = pcall(store.read, id)
  if ok and not entry and id == name then
    ok, entry = pcall(store.read, store.id(cwd, name))
  end
  if not ok or not entry then
    if not ok then
      notify_result(nil, tostring(entry))
    else
      notify_result(
        nil,
        ('No saved workspace %sfor %s. Use `:WorkspaceTools search` to browse saved workspaces.'):format(
          name ~= '' and ('named ' .. notify.code(name) .. ' ') or '',
          notify.code(cwd)
        ),
        vim.log.levels.WARN
      )
    end
    return
  end
  vim.ui.select({ 'Cancel', 'Delete' }, {
    prompt = 'Delete workspace ' .. (entry.name ~= '' and entry.name or entry.cwd) .. '?',
  }, function(choice)
    if choice == 'Delete' then
      notify_result(api().delete({ id = entry.id }))
    end
  end)
end

local function show_info()
  local store = require('workspace_tools.store')
  context:notify(
    vim.inspect({
      state = api().status(),
      directory = store.directory(),
      diagnostic = store.read_diagnostic(),
      records = { store.list() },
    }),
    vim.log.levels.INFO,
    { filetype = 'lua' }
  )
end

local actions = {
  {
    name = 'save',
    label = 'Save the current workspace',
    nargs = '*',
    complete = { workspace_names },
    run = function(name)
      notify_result(api().save({ name = name }))
    end,
  },
  {
    name = 'restore',
    label = 'Restore a saved workspace',
    nargs = '*',
    complete = { workspace_names },
    run = function(target)
      notify_result(api().restore(target))
    end,
  },
  {
    name = 'search',
    label = 'Search workspace history',
    nargs = '*',
    run = function(query)
      api().search({ query = query or '' })
    end,
  },
  {
    name = 'last',
    label = 'Restore the most recently used workspace',
    nargs = 0,
    run = function()
      notify_result(api().last())
    end,
  },
  {
    name = 'delete',
    label = 'Delete a saved workspace',
    nargs = '*',
    complete = { workspace_names },
    run = delete_workspace,
  },
  {
    name = 'delete!',
    nargs = '*',
    complete = { workspace_names },
    run = function(target)
      notify_result(api().delete(target))
    end,
  },
  {
    name = 'stop',
    label = 'Pause automatic workspace operations',
    nargs = 0,
    run = function()
      api().stop()
    end,
  },
  {
    name = 'start',
    label = 'Resume automatic workspace operations',
    nargs = 0,
    run = function()
      api().start()
    end,
  },
  {
    name = 'info',
    label = 'Inspect workspace state and saved records',
    nargs = 0,
    run = show_info,
  },
}

function M.register()
  return registry.create_group('WorkspaceTools', {
    default = 'menu',
    menu = {
      select = function(items, opts, on_choice)
        local ok, adapter = pcall(require, 'selection_tools.command_menu')
        local select = ok and adapter or vim.ui.select
        return select(items, opts, on_choice)
      end,
      items = function()
        local items = {}
        for _, action in ipairs(actions) do
          if action.label then
            items[#items + 1] = { id = action.name, label = action.label, run = action.run }
          end
        end
        return items
      end,
    },
    actions = vim.tbl_map(function(action)
      return {
        name = action.name,
        nargs = action.nargs,
        complete = action.complete,
        run = function(args)
          local value = args.args:match('^%S+%s+(.+)$')
          if value and action.complete then
            -- Completion escapes whitespace and backslashes in workspace names.
            value = value:gsub('\\([ \t\\])', '%1')
          end
          return action.run(value)
        end,
      }
    end, actions),
  }, { desc = 'Choose a workspace tool or run a subcommand' })
end

return M

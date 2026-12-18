local user_command = require('base_tools.user_command')
local registry = user_command.new()
local context = require('workspace_tools.context')
local notify = require('workspace_tools.notify')
local store = require('workspace_tools.store')
local display = require('workspace_tools.display')

local M = {}

local function api()
  return require('workspace_tools')
end

local function workspace_names()
  local cwd = store.normalize(vim.fn.getcwd())
  local names = {}
  for _, entry in ipairs(api().list()) do
    if entry.cwd == cwd and entry.name ~= '' then
      names[#names + 1] = entry.name
    end
  end
  return names
end

local function delete_workspace(target, resolve_target)
  -- Resolve the exact ID before displaying an asynchronous confirmation.
  local entry, err, level = resolve_target(target, '. Use `:WorkspaceTools search` to browse saved workspaces.')
  if not entry then
    notify.send(err, level)
    return
  end

  require('base_tools.select').confirm({
    context = context,
    prompt = 'Delete workspace ' .. (entry.name ~= '' and entry.name or entry.cwd) .. '?',
    yes_label = 'Delete',
    no_label = 'Cancel',
  }, function(accepted)
    if accepted then
      notify.result('Deleted', api().delete({ id = entry.id }))
    end
  end)
end

local function show_info(value)
  context:notify(vim.inspect(value), vim.log.levels.INFO, { filetype = 'lua' })
end

function M.register(resolve_target)
  local actions = {
    {
      name = 'save',
      label = 'Save the current workspace',
      nargs = '*',
      complete = { workspace_names },
      run = function(name)
        local entry, err, level = api().save({ name = name })
        if not entry and not err then
          -- A provider cancelled the save; say so without reporting a failure.
          notify.send('Workspace save cancelled by a session provider', vim.log.levels.INFO)
          return
        end
        notify.result('Saved', entry, err, level)
      end,
    },
    {
      name = 'restore',
      label = 'Restore a saved workspace',
      nargs = '*',
      complete = { workspace_names },
      run = function(target)
        notify.result('Restored', api().restore(target))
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
        notify.result('Restored', api().last())
      end,
    },
    {
      name = 'delete',
      label = 'Delete a saved workspace',
      nargs = '*',
      complete = { workspace_names },
      run = function(target)
        delete_workspace(target, resolve_target)
      end,
    },
    {
      name = 'delete!',
      nargs = '*',
      complete = { workspace_names },
      run = function(target)
        notify.result('Deleted', api().delete(target))
      end,
    },
    {
      name = 'stop',
      label = 'Pause automatic workspace operations',
      nargs = 0,
      run = function()
        api().stop()
        notify.success('Automatic workspace operations paused', 'Paused')
      end,
    },
    {
      name = 'start',
      label = 'Resume automatic workspace operations',
      nargs = 0,
      run = function()
        api().start()
        notify.success('Automatic workspace operations resumed', 'Resumed')
      end,
    },
    {
      name = 'info',
      label = 'Inspect the current workspace',
      nargs = 0,
      run = function()
        local entry, err, level = resolve_target()
        if entry then
          show_info(display.metadata(store.metadata(entry)))
        else
          notify.send(err, level)
        end
      end,
    },
    {
      name = 'info_all',
      label = 'Inspect all saved workspaces and diagnostics',
      nargs = 0,
      run = function()
        local items, errors = store.list()
        show_info({
          state = display.state(api().status()),
          directory = store.directory(),
          diagnostic = display.diagnostic(store.read_diagnostic()),
          records = { vim.tbl_map(display.metadata, items), errors },
        })
      end,
    },
  }

  return registry.create_group('WorkspaceTools', {
    default = 'menu',
    menu = {
      select = function(items, opts, on_choice)
        local ok, adapter = pcall(require, 'selection_tools.command_menu')
        local select = ok and adapter or vim.ui.select
        return select(items, opts, on_choice)
      end,
    },
    actions = vim.tbl_map(function(action)
      return {
        name = action.name,
        nargs = action.nargs,
        complete = action.complete,
        menu = action.label and { label = action.label, run = action.run } or false,
        run = function(args)
          local value = user_command.raw_tail(args)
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

local M = {}

local skip_reasons = {
  auto_save_disabled = 'auto_save is disabled',
  busy = 'another workspace operation was running',
  blocked = 'automatic saving is blocked after a restore failure',
  stopped = 'automatic saving is paused after delete or stop',
  no_ui = 'Neovim has no attached UI',
  stdin = 'the session was started from stdin',
  file_arguments = 'Neovim was started with file arguments',
  suppressed_directory = 'the directory is in suppressed_dirs',
  no_files = 'no listed ordinary file buffers were open',
  cancelled = 'a session provider cancelled the save',
}

local function skip_text(reason)
  return skip_reasons[reason] or reason
end

function M.check()
  vim.health.start('workspace-tools.nvim ' .. require('workspace_tools.version'))

  local version, err = require('workspace_tools.requirements').check()
  if not version then
    vim.health.error(err or 'Dependency check failed', {
      'Check the Neovim and base-tools.nvim versions in the installation requirements',
    })
    return
  end

  vim.health.ok('base-tools.nvim ' .. version .. ' is compatible')

  local issues = {}
  local function problem(level, message, advice)
    issues[#issues + 1] = { level = level, message = message, advice = advice }
  end

  local plugin = package.loaded.workspace_tools
  local state = type(plugin) == 'table' and plugin.status()
  if not state or not state.initialized then
    vim.health.info('Not configured; workspace checks skipped.')
    return
  end

  local store = require('workspace_tools.store')
  local _, errors = store.list()
  for _, err_i in ipairs(errors) do
    problem('warn', tostring(err_i), { 'Inspect :WorkspaceTools info_all and repair the affected workspace record' })
  end

  if state.blocked then
    problem(
      'warn',
      'Auto-save blocked after a restore failure; automatic saves are suspended.',
      { 'Save manually or successfully restore a workspace to resume' }
    )
  end

  if state.stopped then
    problem(
      'warn',
      'Automatic saves are paused after a workspace was deleted or stopped.',
      { 'Run :WorkspaceTools start to resume; existing records are unchanged' }
    )
  end

  if state.last_error then
    problem('warn', 'The last exit save failed: ' .. state.last_error, {
      'Inspect :WorkspaceTools info_all, then retry with :WorkspaceTools save',
    })
  end

  local duplicated_skip = (state.blocked and state.last_skip_reason == 'blocked')
    or (state.stopped and state.last_skip_reason == 'stopped')
  if state.last_skip_reason and not duplicated_skip then
    problem('info', 'The last automatic save was skipped: ' .. skip_text(state.last_skip_reason) .. '.', {
      'Open a project file or run :WorkspaceTools save to record a workspace',
    })
  end

  local last_exit = store.read_diagnostic()
  if last_exit then
    if last_exit.error and last_exit.error ~= state.last_error then
      problem('warn', 'The last recorded exit save failed: ' .. last_exit.error, {
        'Inspect :WorkspaceTools info_all, then retry with :WorkspaceTools save',
      })
    elseif last_exit.reason and last_exit.reason ~= state.last_skip_reason then
      problem('info', 'The last recorded automatic save was skipped: ' .. skip_text(last_exit.reason) .. '.', {
        'Open a project file or run :WorkspaceTools save to record a workspace',
      })
    end
  end

  table.sort(issues, function(a, b)
    if a.level ~= b.level then
      return a.level == 'error'
    end
    return a.message < b.message
  end)

  for _, issue in ipairs(issues) do
    vim.health[issue.level](issue.message, issue.advice)
  end

  if #issues == 0 then
    vim.health.ok('Workspace records and automatic-save state are valid.')
  end

  vim.health.info('Details: :WorkspaceTools info_all')
end

return M

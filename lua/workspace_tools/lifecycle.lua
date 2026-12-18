local config = require('workspace_tools.config')
local notify = require('workspace_tools.notify')
local session = require('workspace_tools.session')
local store = require('workspace_tools.store')

local M = {}

local generation = 0
local exit_save_dedupe = 0.5

local function now()
  local seconds, microseconds = vim.uv.gettimeofday()
  return seconds + microseconds / 1000000
end

---@param state table
---@param target_cwd? string
---@param ignore_busy? boolean
---@return string? reason
function M.denied(state, target_cwd, ignore_busy)
  if not ignore_busy and state.busy then
    return 'busy'
  end
  if state.blocked then
    return 'blocked'
  end
  if state.stopped then
    return 'stopped'
  end
  if #vim.api.nvim_list_uis() == 0 then
    return 'no_ui'
  end
  if state.stdin then
    return 'stdin'
  end

  if not state.explicit and #state.argv > 0 then
    if #state.argv ~= 1 or vim.fn.isdirectory(state.argv[1]) ~= 1 then
      return 'file_arguments'
    end
  end

  local cwd = target_cwd or store.normalize(vim.fn.getcwd())
  for _, path in ipairs(config:get('suppressed_dirs')) do
    if cwd == store.normalize(path) then
      return 'suppressed_directory'
    end
  end

  return nil
end

-- The quit still owns the last ordinary window when no other tab can substitute it.
local function last_window()
  if #vim.api.nvim_list_tabpages() ~= 1 or vim.api.nvim_win_get_config(0).relative ~= '' then
    return false
  end

  local ordinary = 0
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_config(win).relative == '' then
      ordinary = ordinary + 1
    end
  end

  return ordinary == 1
end

-- Expected skips stay in status() only; persisting them would leave a diagnostic
-- for the next session after every ordinary exit.
local expected_skips = {
  auto_save_disabled = true,
  file_arguments = true,
  no_files = true,
  no_ui = true,
  stdin = true,
  stopped = true,
  suppressed_directory = true,
}

-- Exit saves are shared by QuitPre and VimLeavePre. QuitPre runs before the
-- modified-buffer check, so a blocked :qa still records the current layout.
local function record_exit_diagnostic(reason, err)
  if reason and expected_skips[reason] then
    -- The latest exit was uneventful, so an older record no longer describes it.
    pcall(store.clear_diagnostic)
    return
  end
  pcall(store.write_diagnostic, {
    time = now(),
    cwd = store.normalize(vim.fn.getcwd()),
    files = session.files(),
    reason = reason,
    error = err,
  })
end

local function exit_save(state, save)
  local denied = (not config:get('auto_save') and 'auto_save_disabled') or M.denied(state)
  if not denied and #session.files() == 0 then
    denied = 'no_files'
  end

  if denied then
    state.last_skip_reason, state.last_error = denied, nil
    record_exit_diagnostic(denied)
    return
  end

  local started = now()
  if state.last_exit_save_at and started - state.last_exit_save_at < exit_save_dedupe then
    return
  end

  state.last_skip_reason = nil
  local entry, err = save(nil, 'exit_save')
  state.last_exit_save_at = now()

  if entry then
    state.last_error = nil
  elseif err then
    state.last_error = err
    record_exit_diagnostic(nil, err)
    notify.send(err)
  else
    if not state.last_skip_reason then
      state.last_skip_reason = 'cancelled'
    end
    state.last_error = nil
    record_exit_diagnostic(state.last_skip_reason)
  end
end

function M.enable(state, save, restore)
  generation = generation + 1
  -- A crashed process leaves temporary files behind; clear the ones nobody owns.
  pcall(store.clean_temporaries)

  local version = generation
  state.initialized = true
  -- Without {nr}, argv() returns the whole arglist as a List; the generated annotation also allows a string.
  local argv = vim.fn.argv()
  ---@cast argv string[]
  state.argv = state.argv or vim.tbl_map(store.normalize, argv)
  state.stdin = state.stdin or vim.tbl_contains(vim.v.argv, '-')

  local group = vim.api.nvim_create_augroup('WorkspaceTools', { clear = true })
  vim.api.nvim_create_autocmd('StdinReadPre', {
    group = group,
    callback = function()
      state.stdin = true
    end,
  })

  local function startup()
    if generation ~= version or not state.initialized then
      return
    end

    if state.startup_done then
      return
    end

    state.startup_done = true
    if not config:get('auto_restore') then
      return
    end

    local cwd = store.normalize(vim.fn.getcwd())
    local target = #state.argv == 1 and store.normalize(state.argv[1]) or cwd
    if M.denied(state, target) then
      return
    end

    local id = store.id(target, '')
    if vim.fn.filereadable(store.path(id)) == 1 then
      local _, err, level = restore({ id = id }, 'auto_restore')
      if err then
        notify.send(err, level)
      end
    end
  end

  if vim.v.vim_did_enter == 1 then
    vim.schedule(startup)
  else
    vim.api.nvim_create_autocmd('VimEnter', { group = group, once = true, callback = startup })
  end

  vim.api.nvim_create_autocmd('QuitPre', {
    group = group,
    callback = function()
      if last_window() then
        exit_save(state, save)
      end
    end,
  })

  vim.api.nvim_create_autocmd('VimLeavePre', {
    group = group,
    callback = function()
      exit_save(state, save)
    end,
  })
end

function M.disable(state)
  generation = generation + 1
  pcall(vim.api.nvim_del_augroup_by_name, 'WorkspaceTools')
  state.initialized = false
end

return M

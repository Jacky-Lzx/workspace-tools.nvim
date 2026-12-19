local M = {}

local notify = require('workspace_tools.notify')

local function label(item)
  local name = (item.name ~= '' and item.name or vim.fs.basename(item.cwd)) .. ' — '
  return name
    .. vim.fn.fnamemodify(item.cwd, ':~')
    .. ('  [%s]'):format(os.date('%Y-%m-%d %H:%M', item.last_used_at))
    .. (item.missing and ' [missing]' or '')
end

local function choose(item)
  if item then
    notify.result('Restored', require('workspace_tools').restore(item))
  end
end

function M.open(opts)
  local items, errors = require('workspace_tools').list()
  if #errors > 0 then
    notify.send(
      ('Skipped %d invalid bundle(s); see `:checkhealth workspace_tools`'):format(#errors),
      vim.log.levels.WARN
    )
  end

  if #items == 0 then
    notify.send('No saved workspaces. Use `:WorkspaceTools save` to create one.', vim.log.levels.INFO)
    return
  end

  local picker = opts.picker or require('workspace_tools.config'):get('picker')
  local selection
  if picker == 'auto' or picker == 'selection' then
    local ok, backend = pcall(require, 'selection_tools')
    if ok then
      selection = backend
    else
      assert(picker ~= 'selection', 'selection-tools.nvim is unavailable')
    end
  end

  -- The builtin picker edits the initial query against the full list.
  if selection or type(picker) == 'function' then
    if opts.query and opts.query ~= '' then
      items = vim.fn.matchfuzzy(items, opts.query, { key = 'search' })
    end
    if selection then
      return require('workspace_tools.picker.selection').open(selection, items, choose)
    end
    return picker(items, { prompt = 'Workspaces', format_item = label }, choose)
  end

  return require('workspace_tools.picker.builtin').open(items, { query = opts.query, format_item = label }, choose)
end

return M

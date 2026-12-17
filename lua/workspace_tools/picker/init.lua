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
    local _, err, level = require('workspace_tools').restore(item)
    if err then
      notify.send(err, level)
    end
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
  if type(picker) == 'function' then
    if opts.query and opts.query ~= '' then
      items = vim.fn.matchfuzzy(items, opts.query, { key = 'search' })
    end
    return picker(items, { prompt = 'Workspaces', format_item = label }, choose)
  end

  if picker == 'auto' or picker == 'selection' then
    local ok, selection = pcall(require, 'selection_tools')
    if ok then
      if opts.query and opts.query ~= '' then
        items = vim.fn.matchfuzzy(items, opts.query, { key = 'search' })
      end

      local C = require('selection_tools.components')
      return selection.select(items, {
        prompt = 'Workspaces',
        components = {
          C.text({
            get = function(item)
              return item.name ~= '' and item.name or vim.fs.basename(item.cwd)
            end,
          }),
          C.path({ field = 'cwd', path_format = ':~', min_width = 0.3 }),
          C.time({ field = 'last_used_at', format = '%Y-%m-%d %H:%M', min_width = 16, searchable = true }),
          C.text({
            min_width = 9,
            get = function(item)
              return item.missing and '[missing]' or nil
            end,
          }),
        },
      }, choose)
    end

    assert(picker ~= 'selection', 'selection-tools.nvim is unavailable')
  end

  return require('workspace_tools.picker.builtin').open(items, { query = opts.query, format_item = label }, choose)
end

return M

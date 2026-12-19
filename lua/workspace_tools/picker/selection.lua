local M = {}

---@param selection table
---@param items workspace_tools.Metadata[]
---@param choose workspace_tools.OnChoice
---@return any handle
function M.open(selection, items, choose)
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

return M

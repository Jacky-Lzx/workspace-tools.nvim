---@meta

---@alias workspace_tools.Target string|{ id: string } Workspace name, ID, or metadata.

---@class workspace_tools.ListOptions
---@field query? string Fuzzy search against workspace names and paths.
---@field limit? integer Maximum entries after filtering.

---@class workspace_tools.PickerOptions
---@field prompt string
---@field format_item fun(item: workspace_tools.Metadata): string

---@alias workspace_tools.OnChoice fun(item: workspace_tools.Metadata?)
---@alias workspace_tools.Picker
---| 'auto'
---| 'builtin'
---| 'selection'
---| fun(items: workspace_tools.Metadata[], opts: workspace_tools.PickerOptions, on_choice: workspace_tools.OnChoice): any

---@class workspace_tools.SearchOptions
---@field query? string Initial search text.
---@field picker? workspace_tools.Picker Override the configured picker for this search.

---@alias workspace_tools.Hook fun(entry: workspace_tools.Metadata, ctx: workspace_tools.HookContext): boolean?

---@class workspace_tools.Hooks
---@field pre_save? workspace_tools.Hook[]
---@field post_save? workspace_tools.Hook[]
---@field pre_restore? workspace_tools.Hook[]
---@field post_restore? workspace_tools.Hook[]
---@field post_delete? workspace_tools.Hook[]

---@class workspace_tools.Config
---@field directory? string
---@field auto_save? boolean
---@field auto_restore? boolean
---@field suppressed_dirs? string[]
---@field close_filetypes_on_save? string[]
---@field sessionoptions? string
---@field picker? workspace_tools.Picker
---@field hooks? workspace_tools.Hooks

---@class workspace_tools.Status
---@field initialized boolean
---@field configured boolean
---@field released boolean
---@field busy boolean
---@field blocked boolean
---@field stopped boolean
---@field active? workspace_tools.Metadata
---@field explicit boolean
---@field last_skip_reason? string
---@field last_error? string
---@field last_exit_save_at? number
---@field argv? string[]
---@field stdin? boolean
---@field startup_done? boolean

# workspace-tools.nvim

Save editing workspaces and search their restoration history.

## Features

- Store native session layouts, views and named workspace history.
- Restore deliberately while protecting modified buffers.

## Requirements

Neovim **0.12+** and `Jacky-Lzx/base-tools.nvim` 0.1.x (at least 0.1.25) are required. See
[plugin integrations and fallbacks](doc/workspace-tools.txt)
(`:help workspace-tools-integrations`).

## Installation

With a version of plugin-tools.nvim that supports repository manifests,
[`plugin-tools.json`](plugin-tools.json) pulls in base-tools.nvim.

With lazy.nvim:

```lua
{
  "Jacky-Lzx/workspace-tools.nvim",
  main = "workspace_tools",
  dependencies = { "Jacky-Lzx/base-tools.nvim" },
  opts = {},
}
```

Or put this repository and base-tools.nvim on `runtimepath`, then call:

```lua
require("workspace_tools").setup({})
```

## Usage

Call `require("workspace_tools").setup({})` to register `:WorkspaceTools` and
configure automatic operations. Default setup saves on exit. Set
`auto_restore = true` to restore at startup. Save or discard modified buffers
before restoring.

Open the command menu with `:WorkspaceTools`, or run a subcommand directly.

```vim
:WorkspaceTools save Review
:WorkspaceTools search
:WorkspaceTools info
:WorkspaceTools info_all
```

Use `info` for the current workspace and `info_all` for all saved workspaces
and diagnostics. Both show timestamps as local date-times with their age and
list files inside each workspace directory as relative paths.

## Documentation

- [Complete reference](doc/workspace-tools.txt) — `:help workspace-tools`.
- Check saved records and automatic-save state with `:checkhealth workspace_tools`.

## Development

Run from the repository root:

```sh
python3 tests/run.py unit --filter docs
python3 tests/run.py default
```

See [the test workflow](tests/README.md) for dependencies, optional suites and
retained failure evidence. Local development overrides belong in your package
manager configuration; public installation uses the repository above.

[License](LICENSE).

# workspace-tools.nvim

Save and restore workspaces.

## Features

- Store native session layouts, views and named workspace history.
- Restore deliberately while protecting modified buffers.

## Requirements

Neovim **0.13+** and [base-tools.nvim](https://github.com/Jacky-Lzx/base-tools.nvim) 0.1.x (at least 0.1.25) are required.
See [plugin integrations and fallbacks](doc/workspace-tools.txt) (`:help workspace-tools-integrations`).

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

## Usage

`require("workspace_tools").version` returns the installed plugin version.
Use `require("workspace_tools.version")` to read it without loading the main module.

To register `:WorkspaceTools` without a plugin manager, add this to your Neovim configuration.

```lua
require("workspace_tools").setup({})
```

Default setup saves on exit.
Set `auto_restore = true` to restore at startup.
Save or discard modified buffers before restoring.

Open the command menu with `:WorkspaceTools`, or run a subcommand directly.

```vim
:WorkspaceTools save [name]
:WorkspaceTools search
:WorkspaceTools info
:WorkspaceTools info_all
```

Use `info` for the current workspace and `info_all` for all saved workspaces and diagnostics.

## Documentation

- [Complete reference](doc/workspace-tools.txt) — `:help workspace-tools`.
- Check saved records and automatic-save state with `:checkhealth workspace_tools`.

## Development

Run from the repository root. The default command uses local checkouts.
Use `all --remote` to test against the latest GitHub default branches as CI does.

```sh
nvim -l tests/run.lua unit/docs
nvim -l tests/run.lua
nvim -l tests/run.lua all --remote
```

See [the test workflow](tests/README.md) for dependencies, optional suites and
retained failure evidence. Local development overrides belong in your package
manager configuration; public installation uses the repository above.

[License](LICENSE).

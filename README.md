# workspace-tools.nvim

Save editing workspaces and search their restoration history.

## Features

- Store native session layouts, views and named workspace history.
- Restore deliberately while protecting modified buffers.

## Requirements

Neovim **0.11+**. No required plugin dependencies. See
[plugin integrations and fallbacks](doc/workspace-tools.txt)
(`:help workspace-tools-integrations`).

## Installation

With lazy.nvim:

```lua
{
  "Jacky-Lzx/workspace-tools.nvim",
  main = "workspace_tools",
  opts = {},
}
```

Or put this repository on `runtimepath`, then call:

```lua
require("workspace_tools").setup({})
```

## Usage

Default setup saves on exit and leaves startup restoration disabled. Set
`auto_restore = true` to enable it. Native sessions do not store unsaved text;
save or discard modified buffers before restoring.

```vim
:WorkspaceSave Review
:WorkspaceSearch
:WorkspaceInfo
```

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

# Testing

Use Neovim 0.13+ and Git. The Lua runner lives in base-tools.nvim.
The terminal tests use a real PTY and a local RPC socket. Timeout cleanup
uses the system `ps` utility to locate detached children.

## GitHub dependencies

Run the full CI suite from the repository root. No setup step is needed.

```sh
nvim -l tests/run.lua all --remote
```

Each remote test run fetches the current default branch HEAD of `base-tools.nvim`,
`selection-tools.nvim` and `task-tools.nvim` into a fresh temporary directory.
It ignores sibling checkouts and `BASE_TOOLS_PATH`.
A fetch failure stops the run.
Successful runs remove the checkouts unless you pass `--keep`.
Failed runs leave them at the printed path.

The console and `summary.json` record the resolved commit IDs.
To reproduce a run, temporarily replace each repository string in [run.lua](run.lua)
with a table such as `{ repository = 'Jacky-Lzx/task-tools.nvim', revision = '<full SHA>' }`
using the recorded 40-character SHA, then rerun with `--remote`.
The runner is implicit. To reproduce its version too, add this entry to
the `fixtures` table with the SHA reported for base-tools.nvim.

```lua
['base-tools.nvim'] = { repository = 'Jacky-Lzx/base-tools.nvim', revision = '<full SHA>' },
```

## Local development

Local tests use sibling working copies, including uncommitted changes.
Set `BASE_TOOLS_PATH` to override the sibling base-tools path. Run
`nvim -l tests/run.lua fixtures` to install missing siblings without
updating existing ones. Use `--locked` only with explicitly pinned, clean
local dependencies. The default suites are unit and tui. The builtin
picker always runs in the TUI suite. Its selection-tools counterpart skips
when the sibling checkout is absent.

```sh
nvim -l tests/run.lua
nvim -l tests/run.lua --list
nvim -l tests/run.lua --check
nvim -l tests/run.lua unit
nvim -l tests/run.lua unit/session --filter "modified text"
nvim -l tests/run.lua tui/picker
nvim -l tests/run.lua integration
nvim -l tests/run.lua all --output /tmp/new-workspace-test-results
```

The integration suite exercises `selection-tools` and `task-tools`.
Select `integration/tasks` or `integration/selection` to run just one of them.
The runner retains logs and `summary.json` on failure.
Use `--keep` to retain successful results or `--output` to provide a new directory.

## Updating the runner bootstrap

[run.lua](run.lua) declares the plugin dependencies and which tests use them.
[bootstrap.lua](bootstrap.lua) is generated from base-tools.nvim and can
load the runner on a fresh checkout. To refresh it from a sibling checkout,
run the following command from the workspace-tools root and commit any
changes to the generated file.

```sh
nvim -l ../base-tools.nvim/scripts/update-bootstrap.lua .
```

## Adding a test

Place a Lua script under `tests/unit/`, `tests/integration/` or `tests/tui/`.
Discovery is automatic. Keep helpers outside these directories. Every file
runs in a separate Neovim process with isolated XDG directories. Cases within
a file share the editor. Use a new workspace for each case.

```lua
local test = require('base_tools.test')
local helpers = dofile('tests/helpers.lua')
local workspace = require('workspace_tools')

test.it('saves the current directory', function(t)
  local project = helpers.workspace(t)
  helpers.edit('one.txt')
  test.eq(project.cwd, assert(workspace.save()).cwd)
end)

test.run()
```

Use `t:terminal()` for input and process lifecycle scenarios.
Send keys through the PTY and inspect the editor via RPC.
See [the picker test](tui/picker.lua) and [the startup and exit tests](tui/lifecycle.lua).

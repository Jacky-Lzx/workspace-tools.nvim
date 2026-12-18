# Testing

Use Neovim 0.13+ and Git. The Lua runner lives in base-tools.nvim.
The terminal tests use a real PTY and a local RPC socket. Timeout cleanup
uses the system `ps` utility to locate detached children.

## First run

Run these commands from the repository root with space for sibling checkouts.

```sh
nvim -l tests/run.lua fixtures
nvim -l tests/run.lua all --locked
```

Only `fixtures` downloads dependencies. It installs the commits in
[fixtures.lua](fixtures.lua) for base-tools.nvim, selection-tools.nvim and
task-tools.nvim. Existing checkouts must be clean and match the pins.
Neither installation nor testing replaces an existing checkout.

## Local development

Use your working copies without `--locked`. Set `BASE_TOOLS_PATH` to override
the sibling base-tools path. The default suites are unit and tui. The builtin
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

The integration suite exercises selection-tools and task-tools. Select
`integration/tasks` or `integration/selection` to run just one of them.
The runner retains logs and `summary.json` on failure. Use `--keep` to
retain successful results or `--output` to provide a new directory.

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

Use `t:terminal()` for input and process lifecycle scenarios. Send keys through
the PTY and inspect the editor via RPC. See [the picker test](tui/picker.lua)
and [the startup and exit tests](tui/lifecycle.lua).

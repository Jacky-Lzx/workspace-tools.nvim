# Testing

Use Neovim 0.13+, Python 3.9+ and a sibling base-tools.nvim checkout.
Set `NVIM_BIN` to select a different Neovim or `BASE_TOOLS_PATH` to override
the base-tools path. Run these commands from the repository root.

```sh
sh tests/run.sh unit                   # Fast headless checks
sh tests/run.sh unit --filter session  # Session behavior and byte preservation
sh tests/run.sh ui                     # Real terminal and startup/exit behavior
sh tests/run.sh integration            # task-tools and selection-tools
sh tests/run.sh                        # Unit and UI suites
sh tests/run.sh all --locked           # All suites with pinned dependencies
sh tests/run.sh --check                # Check test registration
```

## Adding a test

Use `base_tools.test` in a headless script. Each `test.it` should arrange its
own state. The runner starts a fresh editor per script. Within a script,
`helpers.workspace(t)` creates a temporary project, configures the plugin
with auto-save off and cleans up the editor when the case finishes.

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

Register new scripts in `tests/cases.json`. Keep cross-plugin cases in
`tests/integration/` and real input or process lifecycle cases in `tests/tui/`.
The UI suite runs the builtin picker and also exercises selection-tools when
present. The integration suite requires both sibling plugins.

## Running and debugging

Every registered case gets a fresh process, data/config/cache/state/runtime and
temporary directories. Independent failures do not prevent later cases from
running. Each case has a deadline; timeouts stop its process groups, including
PTY children that create sessions. Failed runs retain `summary.json`, per-case
`output.log`, and the Neovim logs/state written into the case directory. UI
fixtures that manage their own temporary directories still control their own
screenshots/transcripts; include the last relevant frame in failure messages.
`--output` refuses to overwrite an existing directory. CI should always upload
that directory, including when testing fails.

The standard-library-only runner and its regression checks are vendored in each
plugin to keep standalone checkouts independent from personal configuration and
runtime plugin-manager initialization. `cases.json` and behavior assertions
remain owned by this repository. After editing a runner, run its regression
checks and the affected real suites. Avoid bulk changes to behavior assertions
merely to make a runner migration pass.

Cross-plugin revisions are recorded under `fixtures` in `cases.json`. Inspect
those pins before explicitly installing them into absent sibling directories:

```sh
python3 tests/run.py fixtures        # Explicit network operation; never automatic
sh tests/run.sh all --locked         # Exact, clean dependency revisions
```

Installation refuses to replace any existing checkout at a different revision
or with local changes. Local development can omit `--locked`; summaries record
the actual fixture revisions and dirty state. Publish pinned dependency commits
before publishing a consumer CI change that fetches them. Optional third-party
compatibility adapters still require their documented environment paths.

The canonical runner copies live in `plugin-tools.nvim/tests/`. Maintainers can
run `python3 scripts/sync-test-runner.py --check` there to detect drift, or use
`--write` to refresh sibling copies without changing their case manifests.

## Documentation checks

`python3 tests/run.py unit --filter docs` checks local Markdown links and fragments,
README Lua syntax, help entry points and isolated native setup. It does not
download dependencies or write generated tags into the checkout. The canonical
checker is maintained with the shared runner in plugin-tools.nvim.

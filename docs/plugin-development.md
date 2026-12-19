# Neovim plugin development guide

Use this guide when creating a plugin or bringing an existing one into line
with the rest of the collection. [workspace-tools.nvim](https://github.com/Jacky-Lzx/workspace-tools.nvim)
is the reference implementation. [base-tools.nvim](../README.md) supplies shared
mechanisms. Each plugin owns its public API, domain rules and user experience.

**Use the same filename for the same responsibility.** Create a module when
the plugin needs that responsibility. Small plugins can keep private helpers
and state next to the code that owns them.

## Repository layout

A full-featured plugin might look like this. The sections below explain which
parts to include.

```text
example-tools.nvim/
├── .github/workflows/tests.yml
├── .gitignore
├── .luarc.json
├── .stylua.toml
├── LICENSE
├── README.md
├── plugin-tools.json
├── doc/
│   └── example-tools.txt
├── lua/
│   └── example_tools/
│       ├── init.lua
│       ├── version.lua
│       ├── requirements.lua
│       ├── context.lua
│       ├── config.lua
│       ├── commands.lua
│       ├── lifecycle.lua
│       ├── health.lua
│       ├── notify.lua
│       ├── display.lua
│       ├── state.lua
│       ├── store.lua
│       ├── picker/
│       │   ├── init.lua
│       │   └── builtin.lua
│       ├── session/
│       │   ├── init.lua
│       │   └── providers.lua
│       └── integrations/
│           └── selection_tools.lua
└── tests/
    ├── README.md
    ├── run.lua
    ├── bootstrap.lua
    ├── helpers.lua
    ├── unit/
    │   ├── setup.lua
    │   ├── commands.lua
    │   ├── lifecycle.lua
    │   └── docs.lua
    └── tui/
        ├── picker.lua
        └── lifecycle.lua
```

Use `doc/` for Neovim help and `docs/` for contributor guides and design notes.
Declare dependency sources in `plugin-tools.json` for plugins managed by
plugin-tools.nvim. Keep runtime compatibility checks in Lua.

## Choosing modules

| Module | When to include it | Responsibility |
| --- | --- | --- |
| `init.lua` | Every plugin | Public API, setup and coordination between modules |
| `version.lua` | Every plugin | Return the plugin's semantic version string |
| `requirements.lua` | Version constraints or required dependencies | Check compatibility for both startup and health reporting |
| `context.lua` | Using a base-tools context | Create one diagnostic identity shared by the plugin |
| `config.lua` | User options | Defaults, validation, merge rules and configuration access |
| `commands.lua` | Ex commands | Register the root command, menu, completion and argument handling |
| `lifecycle.lua` | Automatic behavior or complex resource ownership | Manage event handlers, timers, pending work and cleanup |
| `health.lua` | Every user-facing plugin | Explain installation problems and current runtime behavior |

A small plugin can stop here. A typical command-driven plugin also has a
domain module such as `formatter.lua`. A larger plugin can add the following
modules as responsibilities become independent.

| Module | Responsibility |
| --- | --- |
| `state.lua` | Runtime state shared across modules, with a clear owner for updates |
| `notify.lua` | Message wording, severity, success summaries and error reporting |
| `display.lua` | Format data into labels, paths, timestamps and readable metadata |
| `store.lua` | Read, validate, write and remove persistent data |
| `actions.lua` | User operations shared by commands, mappings and menus |
| `keymaps.lua` | Define, install and release plugin-owned mappings |
| `theme.lua` | Highlight definitions and colorscheme adaptation |
| `events.lua` | Publish custom events and define their payloads |
| `types.lua` | LuaLS types shared by several modules |
| `constants.lua` | Fixed values shared by several modules |

Keep local constants, types and state private when only one module uses them.
For a library such as base-tools.nvim, expose reusable modules directly and
omit user-facing facilities that have no purpose in the library.

### Growing a feature

Start with `picker.lua`. When the picker gains multiple backends, move its
entry point to `picker/init.lua` and put each implementation in a sibling file.
Remove the old `picker.lua` in the same change. Callers continue to use
`require('example_tools.picker').open(opts)`.

Use directories for independent responsibilities, separate implementations,
or resources with their own lifetimes. File length alone is a poor reason to
split a module.

| Directory | What belongs there |
| --- | --- |
| `picker/` | Picker entry point, backend selection and picker-specific behavior |
| `ui/` | Windows, layout, focus and interaction |
| `render/` | Drawing rows, highlights and decorations |
| `integrations/` | Adapters to other plugins, named after the integration target |
| `providers/` | Interchangeable implementations of a defined contract |
| `sources/` | Data producers for a feature |

Use domain names such as `session/`, `repository/` and `terminal/` for
business logic. Keep a provider registry specific to sessions in
`session/providers.lua`. Prefer precise names such as `parser.lua` and
`matcher.lua` over `utils.lua`, `misc.lua` or `core.lua`.

## A working example

The following files form a small plugin with a configurable greeting.
Place them under `lua/example_tools/`. The example demonstrates a manual
command, so it needs no automatic lifecycle or separate state module.

### `version.lua` and `requirements.lua`

Keep the installed version readable without loading the plugin. Increment
the patch version for fixes, the minor version for compatible features and
the major version for breaking changes to a stable API or configuration.

```lua
return '1.0.0'
```

In `requirements.lua`, return a compatible version on success or `nil, err`
on failure. The versions below are examples. Choose the minimum versions
that support the APIs the plugin uses and test those versions.

```lua
local M = {}

function M.check()
  if vim.fn.has('nvim-0.13') == 0 then
    return nil, 'Neovim 0.13+ is required'
  end

  local ok, dependency = pcall(require, 'base_tools.dependency')
  if not ok then
    return nil, 'Could not load base-tools.nvim. ' .. tostring(dependency)
  end

  return dependency.check('base_tools', '^0.1.25')
end

return M
```

Check required dependencies before loading modules that use them. Load optional
integrations on demand and provide a fallback, such as `vim.ui.select` when a
preferred picker is unavailable. Check tools used by a single feature when
that feature runs. Explain missing tools in health reports.

### `context.lua`

Create the context once. Its owner identifies the source of diagnostics,
notifications and validation errors. Derive a keymap prefix with
`context:with_keymap_prefix('Example')` where needed. Keep configuration and
runtime state in their respective modules.

```lua
return require('base_tools.context').new('example-tools.nvim')
```

### `config.lua`

Declare defaults and validation together. Use `fields` for nested options.
Make list semantics explicit with `replace = true` when user input replaces
the entire default list.

```lua
local validators = require('base_tools.config.validators')
local context = require('example_tools.context')

return require('base_tools.config').new({
  greeting = {
    default = 'Hello',
    validate = validators.nonempty_string(),
  },
}, { context = context })
```

Read options through `config:get('greeting')` or a nested path such as
`config:get('picker', 'backend')`. Reads return copies. Each call to
`config:configure(opts, apply)` starts from defaults. The apply callback
receives the validated candidate before it becomes current. Use that
argument when installation depends on new options. Clean up partial side
effects if installation fails.

### `init.lua`

Expose the documented Lua API through the root module. Keep command
registration in setup so requiring the module alone creates no commands.
Document whether manual calls work before setup. Here `greet()` works with
the default configuration immediately.

```lua
local version, err = require('example_tools.requirements').check()
assert(version, 'example-tools.nvim: ' .. (err or ''))

local config = require('example_tools.config')
local M = { version = require('example_tools.version') }

local unregister_commands

---@param opts? { greeting?: string }
---@return table plugin
function M.setup(opts)
  config:configure(opts, function()
    if not unregister_commands then
      unregister_commands = require('example_tools.commands').register()
    end
  end)
  return M
end

---@return string message
function M.greet()
  return config:get('greeting')
end

---Release owned commands and restore the default configuration.
function M.dispose()
  if unregister_commands then
    unregister_commands()
    unregister_commands = nil
  end
  config:reset()
end

return M
```

### `commands.lua`

Use one namespaced root command. With no arguments, `:ExampleTools` opens
the menu. `:ExampleTools greet` runs the same action directly. Build both
paths from one action definition. Add completion and argument validation
alongside the action, and keep domain operations in the Lua API.

```lua
local user_command = require('base_tools.user_command')
local context = require('example_tools.context')
local registry = user_command.new()
local M = {}

local function greet()
  local message = require('example_tools').greet()
  context:notify(message, vim.log.levels.INFO)
end

---@return fun() unregister
function M.register()
  return registry.create_group('ExampleTools', {
    default = 'menu',
    menu = true,
    actions = {
      {
        name = 'greet',
        nargs = 0,
        menu = { label = 'Show the greeting', run = greet },
        run = greet,
      },
    },
  }, { desc = 'Choose an example tool or run a subcommand' })
end

return M
```

Resolve the root API inside callbacks to avoid a load-time cycle. When an
action needs arguments, let its menu handler prompt for them or set
`menu = false` on that action. For asynchronous confirmation, resolve the
target before prompting and use its stable identity after confirmation.

### `health.lua`

Make `:checkhealth example_tools` usable even when the root module fails to
load. Start with version and dependency checks. Then report optional
integrations, configuration, executables, paths, status and the last error
or reason an operation was skipped, as applicable.

```lua
local M = {}

---Report dependencies without starting the plugin.
function M.check()
  vim.health.start('example-tools.nvim ' .. require('example_tools.version'))
  local version, err = require('example_tools.requirements').check()
  if not version then
    vim.health.error(err, { 'Check the installation requirements in :help example-tools' })
    return
  end
  vim.health.ok('base-tools.nvim ' .. version)
end

return M
```

## Lifecycle and resource ownership

For plugins with automatic behavior, coordinate the public API in `init.lua`
and put event registration and teardown in `lifecycle.lua`. Use
[base_tools.lifecycle](../lua/base_tools/lifecycle.lua) where it fits.

| Public call | Contract |
| --- | --- |
| `setup(opts)` | Validate options and initialize once. Reconfiguration must leave one active set of resources. |
| `enable()` | Resume automatic behavior with the retained configuration. |
| `disable()` | Stop automatic behavior while preserving configuration and manual commands. |
| `dispose()` | Release all owned resources, reset runtime state and restore configuration defaults. |
| `status()` | Return a snapshot that callers can inspect without mutating internal state. |

Omit controls that have no meaning for the plugin. Keep temporary pauses
such as `stop()` and `start()` distinct from disabling the entire integration.

- Track cleanup handles for commands, mappings, autocmds, timers and jobs.
- Invalidate queued callbacks on disable or reconfiguration. A generation
  counter lets a callback detect that its original owner has been replaced.
- Verify buffer and window validity before using them in a delayed callback.
- Release only resources the plugin still owns. Preserve user buffers, saved
  data and commands that another owner has replaced.
- Make repeated disable and disposal safe. Allow setup after disposal.
- Emit readiness events only when a consumer needs to react. Document event
  names, payloads and whether reconfiguration emits them again.

## API boundaries and errors

User configuration and integrations should call documented public APIs.
Keep storage independent of windows and prompts. Keep formatting independent
of notification delivery. Route commands, mappings and picker actions through
the same operation so they share validation and behavior.

Use these conventions for synchronous operations. Document exceptions,
especially cancellation and partial results.

| Outcome | Return value |
| --- | --- |
| Success with data | `value` |
| Success without data | `true` |
| Expected failure | `nil, err` |
| Failure with a suggested notification level | `nil, err, level` |
| Cancellation, if the API supports it | `nil, nil` |
| Successful list query with no matches | `{}` |

Use `assert` or `error` for programmer errors. Validate user options during
setup. Protect third-party callbacks at the integration boundary, release
resources on failure and preserve the original error. For asynchronous APIs,
document the completion callback, cancellation behavior and cleanup owner.

### Notifications

Let Lua callers decide how to present results. Report an error once at the
user-facing boundary. For repeated formatting or severity rules, centralize
them in `notify.lua` and deliver messages with `context:notify()`.

| Situation | Default behavior |
| --- | --- |
| Explicit operation succeeds | Use INFO when confirmation is useful |
| A prerequisite is unmet | Use WARN and explain how to proceed |
| An operation fails | Use ERROR with the cause and relevant target |
| The user cancels | Stay silent unless the outcome would be ambiguous |
| Automatic work succeeds | Stay silent |
| Automatic work fails | Record a diagnostic and surface actionable failures |

For long messages, give the default echo area a short summary and pass the
full text in the notification's `body` option. Keep labels and metadata in
`display.lua` so menus and notifications can share them.

## Shared infrastructure

Check [the base-tools modules](../lua/base_tools/) before introducing a local
utility. Keep domain decisions in the consumer. For example,
`base_tools.user_command` manages command ownership while
`workspace_tools.commands` defines what saving a workspace means to the user.

| Need | Modules under `base_tools` |
| --- | --- |
| Identity, configuration and dependencies | `context`, `config`, `config.validators`, `dependency` |
| Commands and input | `user_command`, `keymap`, `keys`, `input`, `select` |
| Resource management | `lifecycle`, `process`, `timer` |
| Files and data | `file`, `path`, `text`, `table` |
| Editor resources | `buffer`, `window`, `float`, `split`, `view` |
| Visual components | `preview`, `highlight`, `color`, `scrollbar`, `footer`, `border_labels` |
| Testing | `test` |

When multiple plugins implement the same mechanism, consider extracting it
into base-tools with focused tests. Keep base-tools independent of its
consumers. Optional integrations belong in the consuming plugin.

## Naming and Lua style

| Item | Convention | Example |
| --- | --- | --- |
| Repository and help file | Lowercase with hyphens | `workspace-tools.nvim`, `workspace-tools.txt` |
| Lua module and health name | snake_case | `workspace_tools` |
| Files, functions and locals | snake_case | `session_provider.lua`, `register_session_provider` |
| Fixed constants | UPPER_SNAKE_CASE | `DEFAULT_TIMEOUT` |
| Module export table | Local `M` | `local M = {}` |
| LuaLS types | Module-qualified PascalCase | `workspace_tools.SessionContext` |
| Root command and augroup | PascalCase | `WorkspaceTools` |
| Subcommands | Lowercase | `save`, `restore`, `search` |
| User events and highlights | Plugin-prefixed PascalCase | `WorkspaceToolsSaved`, `WorkspaceToolsTitle` |

Use the workspace-tools StyLua settings for new plugins.

```toml
column_width = 120
indent_type = "Spaces"
indent_width = 2
quote_style = "AutoPreferSingle"
```

Group shared imports before plugin-local imports, followed by the export
table, constants, private state, helpers and public functions. End with
`return M` for table modules. Keep type declarations near the code they
describe. Annotate public parameters, optional fields, return values and
callbacks with LuaLS types. Write comments in English and explain decisions,
ownership, race conditions and edge cases.

## Tests and documentation

Use the base-tools Lua runner. In `tests/`, keep fixture declarations and
suite selection in `run.lua`, environment setup in `bootstrap.lua` and reusable
plugin-specific test helpers in `helpers.lua`. Mirror responsibilities in
test names so contributors can find the relevant checks.

| Suite | Coverage |
| --- | --- |
| `unit/setup.lua` | Defaults, invalid options, reconfiguration and failed setup |
| `unit/commands.lua` | Registration, completion, argument parsing, menu dispatch and cleanup |
| `unit/lifecycle.lua` | Repeated enable, disable, disposal, stale callbacks and fresh setup |
| `unit/docs.lua` | Agreement between public commands, configuration and documentation |
| Domain tests | Successful operations, failure paths, cancellation and data integrity |
| `tui/` | Real terminal input, focus, window layout, rendering and cleanup |

Exercise optional integrations both with and without their dependencies.
For asynchronous operations, cover cancellation, timeout and late completion.
Use a real PTY for interactions that depend on terminal behavior.

Provide these runner commands for applicable suites. Run them from the
consumer plugin's repository root.

```sh
nvim -l tests/run.lua
nvim -l tests/run.lua unit
nvim -l tests/run.lua tui
nvim -l tests/run.lua all
nvim -l tests/run.lua all --remote
```

Use sibling checkouts for local development and isolated remote fixtures in
CI. Record resolved revisions so failures can be reproduced. Document
required tools, optional suites and fixture selection in `tests/README.md`.

Organize the README around features, requirements, installation, quick start,
configuration, commands, Lua API, keymaps, events, integrations, health checks,
development and license. Omit irrelevant sections. Keep the full option,
command and API reference in `doc/<plugin>.txt`. Update documentation and
tests alongside public behavior.

### Neovim help style

Follow [workspace-tools.txt](https://github.com/Jacky-Lzx/workspace-tools.nvim/blob/main/doc/workspace-tools.txt)
for the layout of `doc/<plugin>.txt`. Use the lowercase, hyphenated plugin
name without `.nvim` for the filename stem and help tag prefix.

- Start with `*example-tools.txt*`, a literal tab and a one-line summary.
  Put the root tag `*example-tools*` on the `CONTENTS` heading. List sections
  in reading order with aligned links such as `|example-tools-quickstart|`.
- Above each major heading, including `CONTENTS`, put a line of 78 equals
  signs. Use uppercase headings with the tag right-aligned at column 78.
  Leave a blank line before the body. Wrap prose at 78 columns.
- Use backticks for inline code and `|tag|` for help links. Start Lua examples
  with `>lua`, indent the code four spaces and close with `<` on its own line.
  End the file with `vim:tw=78:ts=8:noet:ft=help:norl:`.

Use this section order and keep existing public tags working.

| Section | Tag suffix | What to cover |
| --- | --- | --- |
| Quick start | `-quickstart` | Requirements, minimal setup, first action and expected result. |
| Setup | `-setup` | Loading order and a practical configuration example. |
| Lifecycle | `-lifecycle` | Repeated setup, disable, enable, disposal and retained state. |
| Commands | `-commands` | Root menu, subcommands, arguments, defaults and effects. |
| Lua API | `-api` | Version, calls, return values, errors and side effects. |
| Options | `-options` | A complete setup example with defaults, accepted values and comments explaining each option. |
| Plugin-specific topics | Descriptive suffixes | Integrations, fallbacks, storage or behavior where relevant. |
| Troubleshooting | `-troubleshooting` | Health checks, inspection commands and remedies for common failures. |

In `COMMANDS`, put the root tag on its own line. Give each direct action a
right-aligned tag above the command syntax. Show optional arguments in square
brackets and indent the description four spaces.

```vimdoc
*:ExampleTools*

`:ExampleTools [menu]`
    Choose an action.

                                                          *:ExampleTools-info*
`:ExampleTools info [name]`
    Show the named entry or the current entry when no name is given.
```

Generate tags with `:helptags` in a temporary copy of the help directory.
Check that `:help example-tools`, the contents links and the command tags
open the intended sections. Run the plugin's documentation tests as well.

## Migrating existing plugins

Migrate one plugin at a time. Keep internal moves separate from public API
changes so reviewers can verify compatibility.

1. Inventory documented entry points, downstream imports and existing tests.
   Normalize module names and directory layout while preserving public paths.
2. Consolidate version metadata, dependency checks, context and configuration.
3. Move command definitions into `commands.lua`. Verify completion, menus,
   mappings and existing command consumers.
4. Define resource ownership and test repeated setup, disable and disposal.
5. Align notifications, error returns and health reports.
6. Extract duplicated mechanisms that have a clear shared contract.
7. Run the applicable unit and TUI suites, verify the documentation and check
   CI against the declared dependencies.

When changing a public contract, update dependent plugins and user-facing
migration notes, then choose a version that reflects the compatibility impact.

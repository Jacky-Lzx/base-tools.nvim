# base-tools.nvim

Shared utilities for Neovim plugins.

## Requirements

Neovim **0.13+**.

## Installation

Put this repository on `runtimepath` and require the module you need.
Plugins that use these modules can declare `Jacky-Lzx/base-tools.nvim` as a dependency.

`require("base_tools").version` and `require("base_tools.version")` return the
installed base-tools.nvim version as a semantic version string.

## Dependency versions

Expose `lua/<module>/version.lua` with a single returned version string. A
consumer can check compatible versions from `:checkhealth` or another caller.

```lua
local dependency = require("base_tools.dependency")
local version, err = dependency.check("base_tools", "^0.1.6")
```

`check(module, required)` accepts Neovim's `vim.version.range()` syntax and
returns the compatible version or `nil, err`. It reads metadata from the
current runtimepath or Lua package path without triggering plugin autoload.
Callers decide which dependencies to check and how to report the result.

## Input floats

Open an editable scratch input with a completion callback. A confirmed value is
a string, including the empty string. Cancellation reports nil. The callback is
called once after cleanup. The handle exposes `cancel()` and `get_layout()`.

The prompt stays visible as the editable text scrolls. The left ellipsis shows
when part of the value is outside the viewport. On narrow windows the prompt
moves above the text when space permits. The layout's `win` is the editable
window, and `frame_win` identifies its outer frame and border labels.
Set `completion_cwd` to resolve file or directory completion against a
chosen base directory.

```lua
local input = require("base_tools.input")
local style = { row = 3, border = "rounded" }
local handle = input.open({
  title = "Rename",
  default = { "src/", { text = "old_name", selected = true }, ".lua" },
  style = style,
  validate = function(value)
    return value ~= "" or "Enter a name"
  end,
}, function(value)
  if value ~= nil then
    vim.notify(value)
  end
end)
```

`input.float_options(style, { height = 4, title = "Authentication" })` returns
options for `base_tools.float.open()` without opening a window. A caller can
use the same style for a terminal or an editable input. Input controllers created
with `input.new()` each manage one active input. A newer request in that controller
cancels the previous request. Providers can supply their own layout and completion
callbacks via the controller adapter.

Both `input.open()` and `input.float_options()` accept `border_labels`. Use
`{ top = { center = "Authentication" }, bottom = { right = "Esc cancel" } }`
to label an input frame. Validation and input hints occupy `bottom.left`
while active and restore its configured label when the feedback clears.

## Choice floats

Use `base_tools.select.open()` for a small list of choices. The window arranges
choices horizontally when they fit and stacks them on narrow screens. Arrow
keys and `h`/`l` move the selection, Enter confirms, and Esc cancels. A choice
can define a single-letter or digit shortcut, which takes precedence over a
navigation key with the same binding.

```lua
local handle = require("base_tools.select").open({
  title = "Confirm",
  prompt = "Continue?",
  choices = { { label = "Yes", key = "y" }, { label = "No", key = "n" } },
  default = 2,
}, function(index)
  if index == 1 then
    vim.notify("Accepted")
  end
end)
```

The callback receives the one-based index or nil on cancellation. It runs once,
after cleanup. Call `handle.cancel()` to cancel programmatically. Pass
`block_global_keymaps = true` to shadow existing global Normal-mode mappings
inside the window, so typed keys reach the choices instead of plugin
shortcuts. It defaults to false for `open()`.

Use `base_tools.select.confirm(opts, callback)` for a binary confirmation.
The default buttons are Yes and No, with No selected. Use `yes_label` and
`no_label` to customize the labels, and `yes_key` and `no_key` to change the
single-letter shortcuts (the defaults are y and n; pass false to disable a
shortcut). Each enabled shortcut appears in parentheses after its label, as in
`Yes (y)` and `No (n)`. Only the key character is underlined (`BaseToolsSelectShortcut`).
Set `style.show_shortcuts` to hide these hints in `confirm()` or show them in
`open()` by passing `false` or `true`, respectively.
The keys activate their respective choices, and Esc cancels. The
callback receives true if accepted and false if rejected or cancelled. It runs
once after cleanup, and the returned handle also supports `cancel()`. The confirmation cursor is hidden while the window
has focus and restored when it loses focus. In the TUI, hiding requires
`termguicolors` and terminal cursor-visibility support. Set
`style = { hide_cursor = false }` to keep it visible.

Confirmation shadows existing global Normal-mode mappings inside the window by
default, so shortcuts such as `Alt+h` cannot act on the background layout while
the dialog is open. Pass `block_global_keymaps = false` to keep them active.

Colorschemes can customize both windows through the highlight groups
`BaseToolsSelectNormal`, `BaseToolsSelectBorder`, `BaseToolsSelectTitle` and
`BaseToolsSelectSelected`. Their defaults link to `NormalFloat`, `FloatBorder`,
`FloatTitle` and `PmenuSel`. For a single window, pass
`style = { border = "single", winblend = 10 }`, or set `style.winhighlight`
and `style.selected_hl` to use different highlight groups.

## Local paths

`base_tools.path.absolute(value, { cwd = directory })` makes a local pathname
absolute without expanding environment variables. It normalizes the path
lexically first. The optional `symlinks` setting defaults to `"none"`.
Use `"parent"` to resolve existing ancestors while preserving the last
component, or `"all"` to resolve the last component as well when it exists.
Nonexistent suffixes are preserved in both modes.

`path.contains(root, target)` includes equality and checks directory boundaries.
`path.remap(target, from, to)` changes the root of a contained target and
returns an outside target unchanged. Both compare paths lexically.

`path.relative(base, target)` returns the path from a base directory to a
target. It returns `"."` for an identical path and includes `..` for targets
outside the base. Different filesystem roots return `nil, error`.

```lua
local path = require("base_tools.path")
path.absolute("../docs/a b.md", { cwd = "/project/src" }) -- /project/docs/a b.md
path.contains("/project/src", "/project/src-old/a.lua") -- false
path.remap("/project/src/a.lua", "/project/src", "/project/lib") -- /project/lib/a.lua
path.relative("/project/src", "/project/docs/a.md") -- ../docs/a.md
```

## Error context

Create one context per plugin and pass it to the modules the plugin uses.

```lua
local context = require("base_tools.context").new("my-plugin.nvim")
local config = require("base_tools.config").new({
  width = { default = 40, validate = require("base_tools.config.validators").range(10) },
}, { context = context })
local timer = require("base_tools.timer").new({ context = context })
local jobs = require("base_tools.process").new({ context = context })
```

Errors reported by these operations use `my-plugin.nvim [operation]: message`.
For example, an invalid width is reported as
`my-plugin.nvim [config.resolve]: width must be a finite number greater than or equal to 10`.
Operations without a context return unprefixed errors.

`context:notify(message, level?, opts?)` forwards to `vim.notify` with the
plugin name as the source and default title. It supplies the unprefixed text
as `opts.body` for providers that display a separate title. Neovim's native
notifier still receives the message with the plugin prefix for `:messages`.
Set `opts.title` or `opts.body` to override the displayed title or body.
Use `context:info(message, opts?)`, `context:warn(...)` or `context:error(...)`
for a fixed level. `context:notify_result(ok, err, level?)` reports only failures
with an error, defaulting to ERROR. For example, `context:notify_result(save())`
accepts a function returning `true` or `nil, reason`.

```lua
local context = require("base_tools.context").new("my-plugin.nvim", {
  notify = { compact = true, max_width = 80 },
})
context:info("Saved " .. path, { fallback = "Saved" })
```

Per-call options override context defaults. Opt into `compact` for a single-line
echo that leaves the last screen cell free and keeps the full body for providers.
`max_width` caps the total display cells including the prefix. If the first
line is too wide, `fallback` supplies a shorter message before clipping.
These three options are consumed locally. Other options pass through to
`vim.notify`. Set `compact = false` to disable summarization for one call.

Derive defaults for a feature without changing the parent context. Per-call
options take precedence. Both contexts retain the same source and keymap prefix.

```lua
local jobs = context:with_notify({ title = "Background jobs" })
jobs:warn("Job stopped")
jobs:inspect(status, { summary = "Job status" })
```

`context:inspect(value, opts?)` sends an INFO notification with the full
`vim.inspect(value)` as its Lua body. Without `summary`, the native notifier
receives the inspection itself, subject to the usual compact settings.

Pass `context` in the optional options table when opening a float or preview,
attaching a footer, resolving or installing a keymap, or constructing a command
registry or scrollbar. A lifecycle takes the options table after its module
name and hooks. Standalone command groups and helpers such as `text.clip()`
and `color.mix()` also accept the context in their options table.

Objects retain their context. Configuration sections, float mappings and
border labels, and preview scrollbars inherit it. Plugin callbacks continue
to propagate their own errors by default. Process launch errors retain their existing
`callback(nil, launch_error)` delivery, and completed processes retain the
original exit code and output. The context module can be loaded independently
of the Neovim version check.

For a feature-specific keymap prefix, derive a context with
`context:with_keymap_prefix("File tree")`. Pass that context to a split, float,
or `keymap.install()`, and supply the action description as `desc`.
For example, a description of `"Close"` is registered as `"[File tree] Close"`.
Errors and notices still use the original plugin owner.

## Module lifecycle

Create one lifecycle per feature and call it from the plugin's own activation points.

```lua
local view = require("base_tools.lifecycle").new("my_plugin.view", {
  setup = function(module, opts)
    module.setup(opts)
  end,
  dispose = function(module)
    module.close()
  end,
})

view:configure({ width = 24 })
-- Later, in a command or autocmd:
view:ensure().open()
-- When disabling the feature:
view:dispose()
```

`configure(opts)` saves options and applies them immediately when the module is already managed.
`ensure()` loads the module and runs setup as needed.
`peek()` returns the module only after setup succeeds.
`dispose()` releases owned resources and forgets options.
Neither configuration, inspection nor cleanup requires a cold module.
Lua's module cache is left intact.

A caller that already holds a cached module can supply it as `configure(opts, cached)` or `dispose(cached)`.
This also covers modules used through another entry point.
A setup error is propagated and the module remains eligible for another setup attempt or cleanup.
This utility uses only Lua and can be required by plugins supporting older Neovim versions.

## Timers

```lua
local timer = require("base_tools.timer").new()

timer:start(100, function()
  vim.notify("Ready")
end)
timer:cancel()
timer:close()
```

`start(delay_ms, callback)` replaces any pending callback on that timer.
The callback runs on Neovim's main loop, including when the delay is zero.
`cancel()` also invalidates callbacks already waiting in the main-loop queue.
`close()` cancels the callback and releases the timer.
Create a new timer to schedule work after closing it.

## Scheduling coalesced work

```lua
local refresh = require("base_tools.scheduler").new({
  interval = 33,
  callback = function()
    render()
    return next_delay_ms()
  end,
})
refresh:request()
```

`refresh:request(delay_ms)` queues a main-loop call after an optional finite,
non-negative delay (default 0 ms). Repeated requests share the earliest
deadline allowed by the interval, so a later request can advance a call but
cannot postpone it. Requests during a call queue one follow-up without recursion.
The optional `interval` (default 0 ms) limits requests relative to the start
of the last call. An optional `context` is forwarded to the timer.

Return a finite non-negative delay in milliseconds to wake again independently
of the interval, or nil to sleep until requested. A request supersedes this
automatic wake. Zero still runs asynchronously. `refresh:cancel()` drops
pending work, including the running call's returned delay, and retains the
last start time. `refresh:close()` releases the timer and ignores future requests.


## Process checks

`base_tools.process.is_alive(pid)` probes a positive PID with signal zero.
It returns `true` on success, `false` for ESRCH, and `nil, error` for
inconclusive checks such as permission errors.

## Process groups

```lua
local group = require("base_tools.process").new()
group:run({ "git", "status", "--short" }, { cwd = vim.fn.getcwd() }, function(result, launch_error)
  if launch_error then
    vim.notify(launch_error, vim.log.levels.ERROR)
  elseif result.code == 0 then
    vim.notify(result.stdout or "")
  end
end)
-- When the caller no longer needs the result:
group:close()
```

`run(argv, opts, callback)` takes `vim.system()` arguments and schedules its completion callback on Neovim's main loop.
It returns the `vim.SystemObj` on success, or `nil` if launch fails or the group is already closed.
Use `process:kill(15)` on the returned handle to stop one process. Its callback still runs if the group remains open.
The callback receives the system result, including nonzero exit codes, or `nil, launch_error` if the process could not start.
`close()` marks the group cancelled, sends SIGTERM to its running processes, and skips pending completion callbacks.
It is safe to close a group more than once. Calls to `run()` on a closed group are ignored.

## Lua value transfer

Use `base_tools.serialize` to transfer trusted configuration between instances
of the same Neovim executable. Send the encoded string over RPC.

```lua
local serialize = require("base_tools.serialize")
local prefix = "file:"
local source = serialize.encode({ label = function(path) return prefix .. path end })
-- In the receiving instance
local config = serialize.decode(source)
assert(config.label("init.lua") == "file:init.lua")
```

`encode(value)` accepts nil, booleans, numbers, strings, tables and Lua functions.
It preserves cycles, shared references and shared upvalues within one transfer.
Only raw table entries are copied. Metatables and custom function environments
are omitted. Globals resolve in the receiver. C functions, userdata, cdata and
threads raise errors, including when captured by a closure.

`decode(source)` executes Lua code and raises errors on failure. Use only trusted
output from `encode`. The bytecode depends on the Lua runtime.

## Keys

```lua
local keys = require("base_tools.keys")
local sequence = keys.encode("<Left>")
vim.api.nvim_feedkeys(sequence, "n", false)
```

`encode(notation, do_lt?)` converts textual key notation to Neovim's internal key sequence.
Set `do_lt` to `true` to translate `<lt>` into a literal `<`.
Pass already encoded sequences directly to APIs that accept internal key sequences.

## Keymaps

```lua
local keymap = require("base_tools.keymap")
local bindings = keymap.resolve({
  ["<CR>"] = { "open", desc = "Open selection" },
  q = false,
}, { actions = { open = true } })

local binding = bindings[1]
local cleanup, previous = keymap.install("n", binding.lhs, function()
  vim.notify("Open selection")
end, { buffer = 0, desc = binding.desc })
-- When the caller releases the buffer:
cleanup()
```

`resolve(spec, opts)` returns `{ lhs, actions, desc }` records in key order.
Each entry accepts an action name, Lua function, action list with optional `desc`, or `false` to skip the binding.
The caller executes the action list.
Pass an action registry to validate action names, or leave it out for dynamic dispatch.
Set `check_aliases = true` to reject keys that encode to the same typed sequence.

Use `resolve_config(spec, opts)` for public keymap settings. The specification
uses `{ strategy = "merge", bindings = { ... } }`. Merge is the default and
inherits `opts.defaults` by key. A binding of `false` removes an inherited key.
With `strategy = "replace"`, the supplied bindings define the entire keymap.
The resolver accepts the same action registry and other options as `resolve()`.

Pass `defaults` in the resolver options to overlay user bindings on a default keymap.
Each supplied key replaces its entire binding, and `false` skips the binding.
Omit the user keymap to use the defaults alone. Without `defaults`, pass the complete keymap.
A single named action inherits the `desc` of its action table when the binding omits a description.
In that case the resolved record also sets `desc_inherited = true`.

`install(mode, lhs, callback, opts)` installs one Lua mapping in a single mode, using the options accepted by
`vim.keymap.set()`.
It returns an idempotent cleanup function and the prior mapping in the same scope, if present.
Cleanup restores that definition while the installed callback still owns the key.
With overlapping managed mappings it skips owners that have already released their mapping.

In a non-expression mapping callback, call `keymap.replay(lhs, previous)` to run
the prior mapping returned by `install()`. It calls Lua handlers directly,
evaluates expression right-hand sides in the current context and queues
returned keys before pending input. With no prior mapping, it queues `lhs`
without remapping. Replay follows the saved remapping and expression keycode
options and skips previously released owners.

## Configuration

```lua
local validators = require("base_tools.config.validators")
local config = require("base_tools.config")
local cfg = config.new({
  buffer = {
    default_choice = "enabled",
    choices = {
      enabled = {
        fields = {
          signs = { default = false, validate = validators.type("boolean") },
          debounce = { default = 100, validate = validators.range(0, 1000) },
        },
      },
      disabled = { value = false },
    },
  },
  mappings = { default = { q = "close" }, replace = true },
})
cfg:configure(user_options, apply_options)
local signs = cfg:get("buffer", "signs")
cfg:validate({ "buffer", "debounce" }, 250)
cfg:toggle({ "buffer", "signs" }, true, apply_options)
```

`new(definition)` builds an independent configuration from the option definitions.
Use `default`, `validate` and `replace` on an option to declare its default value, validator and merge behavior.
Omit `default` for an option with no built-in value.
A section has a `fields` table for its children and derives its default table from them unless it supplies `default`.
Unknown options are rejected at the root and in every section declared with `fields`, including section choices.
For dictionaries with dynamic keys, declare a table option without `fields` and use a validator such as `map_of`.
Section validators run after their child rules and can check relationships between their values.
`choices` declares named alternatives that are either distinct scalar `value`s or a single section with `fields`.
`default_choice` selects the alternative that supplies the default value.
When a literal matches, validation skips the section's child rules and section-specific validator.
When user options select a table branch whose default choice is a literal, `resolve()` merges the supplied table over
the table branch defaults. `replace = true` still uses the supplied value as a whole.

Each instance owns its defaults and current configuration.
`resolve(opts?)` merges overrides with defaults, validates the result, and returns a detached candidate.
`configure(opts?, apply?)` merges overrides with defaults, validates the result, and applies it as the current
configuration.
`change(path, value, apply?)` validates and writes one option in the current configuration.
An exact field rule can accept setting a missing option or clearing it with `nil`.
The parent table must exist, and clearing a field requires its validators to accept `nil`.
`toggle(path, value?, apply?)` uses `change()` to update an existing boolean option and returns the new value.
Omit `value` to invert the current value or supply `true` or `false` explicitly.
`reset()` restores the original defaults.

`section(...)` returns a live view at a path in the configuration. For example,
`local keymap = cfg:section("compare", "keymap")` creates a view that follows later configuration changes.
`keymap:get(...)` reads a copy at a path relative to the section. `keymap:merge(overrides)` builds a detached
candidate from the current section, honoring its replacement and choice rules. Validation uses the full
candidate configuration and checks the same paths as `validate()`. Calling `keymap:merge()` reads a copy of
the current section.

An option or section validator `validate(value, get)` receives a copy of the associated value.
Return `true` if the value is valid or `false, message` for an error prefixed with the option path.
Use `get(...)` to read related values from the candidate.
Full writes validate all field rules.
`change()` and the read-only `validate(path, value)` validate the changed path, its ancestor rules and any rules
below a replaced section.

`base_tools.config.validators` provides `type(name)`, `range(min?, max?, opts?)`, `integer(min?, max?)`, `one_of(values)`,
`optional(rule)`, `any_of(...)`, `nonempty_string()`, `list_of(item_rule)`,
`map_of(value_rule, key_rule?)` and `keymap(opts?)`.
Ranges accept finite numbers and include both bounds by default.
Omit either bound with `nil` to leave that side open.
Set `exclusive_min = true` to exclude the lower bound. For example, `range(0, nil, { exclusive_min = true })`
accepts finite positive numbers.
`one_of` accepts a list of scalar values, and `optional` also accepts `nil`.
`any_of` tries the supplied validators in order and accepts the first successful alternative.
`list_of` accepts contiguous lists, including an empty list, and reports the index of an invalid item.
`map_of` checks all table values and can also check each key.
Both pass the configuration getter to their child validators.
`keymap(opts?)` validates a `{ strategy, bindings }` specification using the
options accepted by `keymap.resolve_config()`. It returns the resolver's
diagnostic if validation fails.

The optional `apply(candidate)` callback runs only after validation succeeds and raises if application fails.
The apply callback receives a detached copy.
If a validator or the apply callback fails, the instance keeps the previous configuration.
Validation and writes to the same instance from inside these callbacks raise an error.

`get(...)` reads a path from the current configuration and copies the result.
With no keys it returns a copy of the whole configuration.
Missing paths return `nil`.

`resolve()` merges dictionaries recursively and replaces lists.
Options declared with `replace = true` use the supplied value as a whole, including an empty table.
Supplied `false` values override defaults.

## User commands

```lua
local commands = require("base_tools.user_command").new()
local cleanup = commands.create("ExampleInfo", function()
  vim.notify("Example info")
end, { desc = "Show example info" })
cleanup()
```

Keep one registry per plugin.
`create(name, callback, opts?, buffer?)` registers a command and returns a cleanup function for that registration.
`delete(name, buffer?)` removes the current command owned by that registry.
Pass a buffer number for a buffer-local command or `0` for the current buffer.
Omit the buffer to register a global command.
Registration rejects commands owned elsewhere.
Cleanup checks ownership again so a later replacement keeps its command.

Pass `on_error = function(err, name, args) ... end` to `new()` to handle
exceptions from that registry's Lua command callbacks, including subcommands.
The handler receives the original error, the registered command name, and
Neovim's command arguments. Commands propagate exceptions normally when no
handler is supplied. Ex-string commands use Neovim's own error handling.

```lua
local context = require("base_tools.context").new("my-plugin.nvim")
local commands = require("base_tools.user_command").new({
  context = context,
  on_error = function(err)
    context:notify(err, vim.log.levels.ERROR)
  end,
})
```

Use `create_many(definitions, buffer?)` for several commands in the same scope.
Each definition is `{ name, callback, opts? }`.
The returned cleanup functions follow the definition order.
Duplicate names and ownership conflicts are checked before registration.
If Neovim rejects a later definition, earlier successes remain owned by the registry and can be removed with `delete()`.

For a custom `complete` callback, call
`require("base_tools.user_command").match_candidates(candidates, lead)` with
a list of literal candidates and Neovim's current argument prefix. Empty input
keeps the input order. When `wildoptions` contains `fuzzy`, matches are ranked
by `matchfuzzy()`. Otherwise, candidates are filtered by prefix.

Use `create_group(name, spec, opts?, buffer?)` when an Ex command selects an action with its first argument.
Inside an action callback, `base_tools.user_command.raw_tail(args)` returns the
original text after the action name, preserving internal spaces and backslashes.
It returns `nil` when the action has no arguments.

```lua
commands.create_group("Example", {
  default = "info",
  actions = {
    { name = "info", run = show_info },
    { name = "export", run = export_file, complete = { "file" } },
    { name = "install", run = install, nargs = "*", complete = complete_packages },
  },
}, { bang = true })
```

Each handler receives Neovim's original command arguments, including the action in `fargs[1]`.
Pass options such as `bang`, `range`, and `bar` directly to Neovim.
Groups default to `nargs = "*"`. Use `nargs = "+"` to require an action.

Each action can declare `nargs` as `0`, `1`, `"?"`, `"*"` or `"+"`. This
counts only the arguments after the action name and limits their completion.
Unknown actions report an Ex error listing the available subcommands.
Use `on_unknown(args)` to override this behavior.

Set `complete` to a function to supply candidates for every argument after the action.
To use different providers by position, pass a table such as `{ "file", complete_tags }`.
A string delegates to a native completion type such as `"file"`.
A list or a function returning a list supplies literal candidates, matched according to `wildoptions`.
Function providers receive `lead`, `line`, `cursor`, the already completed `args` after the action, and
the one-based argument `index`.
The module's `group(name, spec, opts?)` returns a definition tuple for `create_many()`.

Set `menu = true` to add a `menu` subcommand. It lists the actions in declaration order. Choosing a generated item fills the command
line with the action and leaves it ready for arguments or confirmation.
Set `default = "menu"` to open it when no action is supplied.

An action can set `menu = false` to stay available from the command line and
completion while being hidden from the picker. Set `menu = { label = "…",
run = callback }` to describe the item and optionally run a callback on
selection. Without `run`, selection still fills the command line. To present
several choices for one subcommand, pass a list of menu entries with distinct
`id` values. Each entry can also set a `name` for a custom picker.

A menu table can set `prompt` and `items(defaults)`. The callback gets a fresh
copy of the generated items each time the menu opens and returns the list to
display. Each item has an `id`, a `label` and a `run()` callback. The callback
can reorder, filter, or rename items, replace their handlers, or return a
custom list. Items can include a `name` for a custom picker to display.

Set `menu.select(items, opts, on_choice)` to use a selector for this menu.
It follows the `vim.ui.select()` callback contract. The registry restores the
original window and runs the selected item. By default, `user_command.select_menu(items, opts, on_choice[, fallback])`
loads `selection_tools.command_menu` when the menu opens. If unavailable, it
uses `fallback` or the current `vim.ui.select`. Set `menu.select = vim.ui.select`
to bypass adapter discovery.

## Colors and highlights

```lua
local color = require("base_tools.color")
local highlight = require("base_tools.highlight")

local normal = highlight.resolve("Normal")
local background = normal.bg or 0x202020
local tinted = color.mix("#89b4fa", background, 0.15)
vim.api.nvim_set_hl(0, "ExampleTint", { bg = tinted })
```

`color.mix(foreground, background, amount)` accepts RGB integers or `#rrggbb` strings and returns an RGB integer.
`amount` is the foreground weight from 0 to 1.
Use `color.hex(value)` to format an RGB value as a lowercase color string.

`highlight.resolve(name)` follows links in the global highlight namespace.
It returns the resolved definition, or an empty table for missing groups and link cycles.
Reading a group leaves its definition and the active window untouched.

## Text

```lua
local text = require("base_tools.text")

local clipped, first, last, offset = text.clip("src/main.lua", 9, { side = "start" })
```

`clip(value, cells, opts?)` clips a single line to a terminal cell budget, keeping whole display characters.
The default `side = "end"` retains the prefix, and `side = "start"` retains the suffix.
The default ellipsis is `"…"`.
Set `ellipsis = false` to omit it or supply a custom string.
A marker that exceeds the budget falls back to a dot if it fits.

The returned zero-based byte range `[first, last)` identifies the retained
source text. `offset` is the byte column where that text starts in the output.
For an unchanged string the range is `[0, #value)` and the offset is zero.

- `chars(value)` iterates Neovim display characters in bounded batches.
- `clean(value, opts?)` strips ASCII controls, preserving tabs and newlines
  unless `tab` and `newline` replacements are supplied.
- `width_key()` tracks display width settings for layout caches.
- `max_width(value, maximum?)` measures the widest line of a string or chunk list,
  capped at the optional cell budget.
- `wrap(value, width, { limit = n })` returns up to n lines. Omit the options
  for all lines. Explicit line breaks preserve blank lines. Characters wider
  than the line become `?`. Nonpositive widths or limits return no lines.
- `flatten_chunks(chunks, opts)` returns one line and spans of the form
  `{ start_byte, end_byte, highlight, metadata }` with zero-based exclusive ends.
  Empty and unstyled chunks produce no spans. Optional `padding` adds leading
  spaces and `width` pads to a minimum display width without clipping.
- `chunks_text(chunks)` concatenates the text, preserving newlines.
- `clip_chunks(chunks, width, opts?)` fits styled chunks onto one line using
  the same character handling as `wrap_chunks`. Overflow or a newline adds
  an ellipsis with the optional `opts.ellipsis_hl` highlight.
- `wrap_chunks(chunks, width, opts?)` returns lines of `{ text, highlight, style }`
  chunks. Keep display characters together when splitting input into chunks.

## Text tables

```lua
local lines = require("base_tools.table").render({
  width = 32,
  columns = {
    { key = "name", header = "Client", priority = 100 },
    { key = "root", header = "Root", truncate = "start" },
  },
  rows = {
    { name = "lua_ls", root = "~/projects/base-tools.nvim" },
  },
})
```

`render(opts)` returns buffer-ready lines. Set `width` to the available display
cells and render again on resize. Column keys can be strings or positive
integers. Cells accept strings, numbers and booleans. Missing cells are empty,
and control characters become spaces. The column gap defaults to two cells.

Columns use the width of their widest value or header when space permits.
Lower `priority` values shrink first, with rightmost columns losing ties.
`min_width` sets the width to retain when shrinking, capped at the natural
width. It defaults to the header width, or one cell for an unlabelled column.
When those widths still exceed the budget, low-priority columns are hidden
and the remaining columns can regain width. The last visible column may
shrink below its minimum. `truncate = "start"` keeps the suffix of a value.

### Highlighted tables

`render_chunks(opts)` accepts the same scalar cells as `render` and also accepts
one `{ text, highlight }` pair per cell or header. A string or highlighted
`separator` replaces the numeric gap. Its display width counts toward the budget.
The second return value contains renderer-ready byte spans for each line,
including the header if present. Padding stays unstyled.

```lua
local lines, spans = require("base_tools.table").render_chunks({
  width = 32,
  separator = { " │ ", "Comment" },
  columns = { { key = "client" }, { key = "status" } },
  rows = { { client = "lua_ls", status = { "Attached", "DiagnosticOk" } } },
})
renderer:render(lines, spans)
```

## Scratch buffers

```lua
local buffer = require("base_tools.buffer")
local buf = buffer.scratch({ bufhidden = "wipe", name = function(id)
  return "example://output/" .. id
end })

vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Temporary output" })
vim.api.nvim_open_win(buf, false, { win = 0, split = "right" })
```

`buffer.scratch(options?)` creates an unlisted scratch buffer and applies the supplied buffer-local options.
By default, `bufhidden = "hide"` keeps the buffer available for reuse.
Use `bufhidden = "wipe"` to delete it when its last window stops displaying it.
An optional `name` sets the buffer name before applying the supplied options.
Pass a string or a function that receives the new buffer ID and returns the name.
If naming or setting options fails, the function deletes the new buffer.

## Incremental rendering

```lua
local renderer = require("base_tools.renderer").new({
  buf = buf, namespace = vim.api.nvim_create_namespace("example"), modifiable = false,
})
renderer:render({ "中", "ready" }, { { { 0, 3, "Title", 110 } } })
```

Use a dedicated buffer and namespace. Each row holds zero-based byte spans
`{ start, exclusive_end, highlight, priority_or_extmark_options }`. Omit the
fourth field for default options. Resolve application metadata before rendering.
Treat frames as immutable. Changed lines and highlights update independently.
External text edits trigger a full redraw. Call `renderer:invalidate()` after
clearing marks externally. By default the previous modifiable setting is restored.

## Window footers

```lua
local footer = require("base_tools.footer").attach(win, {
  left = "Enter: open  q: close",
  right = "5 files",
})
footer:update({ right = "7 files" })
footer:close()
```

A footer uses the local statusline for the buffer displayed in `win`.
Neovim's `laststatus` option controls where the statusline is visible.
Labels are plain text. When the window is narrow, the right label is hidden
before trimming the left label to the available display width.

`update(opts)` replaces only the supplied labels. An empty string clears a
label. `close()` restores the previous local statusline if the footer still
owns it. A window can display another buffer with its own statusline, and the
footer becomes visible again when its buffer returns. Attaching a new footer
to the same window and buffer replaces the earlier one.

## Splits

`base_tools.split` owns a normal split and its scratch buffer. It exposes the
window, buffer and tabpage through `view.win`, `view.buf` and `view.tab`.

```lua
local view = require("base_tools.split").open({
  config = { split = "left", win = -1, width = 32 },
  enter = true,
  buf_options = { filetype = "my-panel" },
  win_options = { winfixbuf = true, winfixwidth = true },
  on_close = function()
    -- Release resources owned by the feature.
  end,
})

view:map("n", "q", function()
  view:close()
end, { silent = true, desc = "Close panel" })
```

Use `on_buffer(buf)` to initialize buffer metadata before displaying the
split. `view:valid()` checks that the split still displays its scratch buffer.
`view:map()` installs buffer-local mappings that are released with the buffer.
The `on_close` callback runs once on explicit close, native window or tab
closure, buffer wipeout, or rollback after a failed setup.

When `view:close()` closes the last regular window in a tab, the window is
reused so the tab stays open. An optional `fallback(view)` can return a
replacement buffer handle and a table of window options to apply after the
buffer switch. A missing or invalid replacement uses a normal empty buffer.
A native `:tabclose` follows Neovim's usual tab-closing behavior.

## Floats

```lua
local float = require("base_tools.float")
local view = float.open({
  config = { relative = "editor", row = 2, col = 2, width = 20, height = 1, style = "minimal" },
  win_options = { wrap = false },
})

vim.api.nvim_buf_set_lines(view.buf, 0, -1, false, { "Floating text" })
view:update({ width = 28 })
view:close()
```

`open({ config, buf?, enter?, buf_options?, win_options? })` forwards `config` to Neovim.
It opens without entering the window by default.
Set `config.focusable` to control whether the window can subsequently receive focus.

The returned handle has `win` and `buf` IDs.
`view:valid()` checks the window, `view:update(config)` applies changes to the same window,
and `view:close()` closes it.
Update returns false if the window has closed.
When `open` allocates the buffer, the handle owns it and releases it on close.
A supplied buffer remains under the caller's ownership and follows its own `bufhidden` option.
`float.scratch(buf_options?)` is an alias for `buffer.scratch(buf_options?)`.

### Float geometry

`float.border_size(border)` returns extra columns and rows for named or custom
borders. `float.center({ width = 80, height = 16, border = "rounded" })` returns
an editor-relative window config, defaulting to no border. Optional
`margin.horizontal` and `margin.vertical` reserve space on each side.
Pass `area = float.available_area()` to exclude the tabline, command area and
a status row when enabled (also reserved with `laststatus=1` across split changes).
A custom area uses zero-based `row`, `col`, `width` and `height`.

### Float keymaps

`view:map(mode, lhs, callback, opts?)` works on floats and previews. It installs
a buffer-local mapping while the window has focus by default. A float or
preview opened with `keymap_scope = "buffer"` keeps the same mapping across
focus changes. Use this scope when each displayed buffer is dedicated to the
float, so a keymap picker can verify the mapping while it has focus.

In either scope the binding follows the displayed buffer and restores the
previous mapping on buffer switch, close, or detach. The default focus scope
also restores it on focus loss. The returned function removes it early.

```lua
local unmap = view:map("n", "q", function()
  view:close()
end, { nowait = true, desc = "Close preview" })
```

### Border labels

Set any of the left, center, and right positions on the top and bottom
borders of a float:

```lua
local float = require("base_tools.float")
local label = require("base_tools.label")
local view = float.open({
  config = {
    relative = "editor", row = 2, col = 2, width = 48, height = 8, border = "rounded",
  },
  border_labels = {
    top = {
      left = label.filename("lua/base_tools/float.lua"),
      center = " Lua ",
      right = " LuaLS ",
    },
    bottom = {
      left = label.path("lua/base_tools/float.lua", { highlight = "Comment" }),
      right = { { " 42% ", "DiagnosticInfo" } },
    },
  },
})

view:set_border_labels({ bottom = { right = " 100% " } })
view:set_border_labels({ top = { center = false } })
```

A slot accepts a single-line string, Neovim-style `{text, highlight}` chunks, or a file label with `kind`, `value`,
and an optional `highlight`.
Use `kind = "path"` to display the supplied path, or `kind = "filename"` to display its last component.
Path labels shorten from the start to keep the filename visible on narrow windows.
Both kinds show control characters in printable form and work with `view:set_border_labels()`.
The `label.path(path, opts?)` and `label.filename(path, opts?)` constructors return these tables and accept
an optional `opts.highlight`.

Omitted slots retain their values.
Pass `false`, an empty string, an empty list, or a file label with an empty `value` to clear a slot.
Pass `top = false` or `bottom = false` to clear a whole edge.
Clearing the last slot restores that edge's native title or footer, if configured.

Labels track window width in display cells.
Left and right take precedence when space is tight.
The center stays centered and may be shortened or hidden.
An edge needs a visible horizontal border to display its labels.


## Window and tab attachments

Use `base_tools.window.attach(win, opts?)` to manage mappings and window-local
options in an existing split or float. By default, `window:map()` installs
mappings while the window is focused and follows changes to its buffer. Use
`keymap_scope = "buffer"` for a dedicated buffer whose mappings should stay
available while the window is unfocused.

Use `base_tools.view.attach(tab, { on_close = callback })` to manage several
windows in a tab. Each window can have its own options and mappings.

```lua
local view = require("base_tools.view").attach(tab)
local pane = view:attach_window(win, { win_options = { number = true } })
pane:map("n", "q", close_tab, { desc = "Close tab" })
```

`view:detach()` and `window:detach()` release their mappings and restore the
previous bindings. Normal window and tab closure also clean up the attachments.
The underlying buffers belong to the caller.

Use `base_tools.window.set_options(win, opts)` to set local options for the
window and its current buffer.

Use `base_tools.window.override_options(win, { foldenable = false })` for a
temporary window-local option change. The returned cleanup function can be
called repeatedly. It restores earlier values when the override still owns the
option, including when nested overrides are released out of order.

## File I/O

`base_tools.file.ensure_directory(path, opts)` creates missing parents,
returning `true` for an existing or newly created directory and `nil, error`
on failure. New directories use `opts.mode` (default 448, octal 0700),
subject to umask. Existing permissions are preserved.

`base_tools.file.read_all(path)` reads the complete file as raw bytes
synchronously. It returns a string on success or `nil, error` on an I/O failure.
Use it for files small enough to read on the editor thread.

`base_tools.file.read_json(path)` decodes a complete file and returns the value
or `nil, error`. JSON false and null decode to `false` and `vim.NIL`.
`base_tools.file.write_json_atomic(path, value, opts)` uses compact
`vim.json.encode` output by default, with no final newline. It accepts the
same `mode` and returns the same results as `write_atomic`. Encoding or
formatting errors return `nil, error` and leave the destination untouched.

For reproducible, human-readable files, the formatting options can be used
independently. `indent` is a nonnegative number of spaces per level (zero
keeps output compact). `sort_keys` sorts object keys recursively and preserves
array order. `trailing_newline` adds a single LF.

```lua
local file = require("base_tools.file")
assert(file.write_json_atomic(path, value, {
  indent = 2,
  sort_keys = true,
  trailing_newline = true,
}))
```

`base_tools.file.temporary_path(directory, ".vim")` generates a candidate
path. Reserve it with `write_exclusive`. In a private directory, call
`base_tools.file.clean_temporaries(directory, opts)` to remove regular files
whose writer PID is known to be gone. It returns the number removed.
Set `opts.suffix` to select an exact temporary suffix and/or supply
`opts.atomic_target(name)` to select atomic writes by destination basename.
Omitted selectors match nothing.

`base_tools.file.write_atomic(path, bytes, { mode = 384 })` writes a sibling
temporary file and renames it over `path`, replacing an existing file with the
complete new contents. It returns `true` on success or `nil, error, code` on an
I/O failure. A failed write or rename removes the temporary and leaves the
destination unchanged. Create parent directories separately.

`base_tools.file.write_exclusive(path, bytes, { mode = 384 })` creates and
synchronizes a regular file. It returns `true` on success or `nil, error, code`
on an I/O failure. The existing path is preserved if the exclusive open fails.
A write, synchronization or close failure triggers cleanup of the new file.
Create parent directories separately.


`base_tools.file.read_prefix(path, max_bytes, callback)` reads at most
`max_bytes` raw bytes from a regular file. The callback runs on Neovim's main
loop with `(err, data, truncated)`. The returned function cancels delivery and
skips any remaining read stages once the current filesystem operation returns.
Callers choose how to interpret binary data or display partial text.

## Previews

```lua
local preview = require("base_tools.preview")
local view = preview.open({
  config = { relative = "editor", row = 2, col = 2, width = 24, height = 5 },
  lines = { "A document" },
  scrollbar = true,
})

view:set_lines({ "New content" })
local _, position = view:scroll(4)
view:close()
```

`preview.open(opts)` accepts the same window and buffer options as `float.open`, optional initial `lines`,
and `scrollbar = true` or a table of scrollbar highlight options.
The float's `border_labels` option and `view:set_border_labels()` are also available on previews.
Previews use wrapping and smooth scrolling by default.
`view:set_lines(lines)` replaces the contents, `view:update(config)` changes the window geometry,
and `view:scroll(rows)` moves the viewport without scrolling beyond its last full page.
Positive rows scroll down.

`view:fit_height({ max_height = 12 })` fits the height at the current width, accounting for wrapping and concealed lines.
It returns the resulting window height, or `nil` if the preview is closed.
The height is at least one row.
Call it again after changing the width or contents when you want to refit.
Use `view:content_height({ max_height = 12 })` to measure the same height without resizing, then include that height
in an update alongside the window position.

Use `view:set_content({ lines = lines, border_labels = labels })` to replace the contents and update selected border
slots in one call.
For example, when switching to another file:

```lua
local label = require("base_tools.label")
view:set_content({
  lines = new_lines,
  border_labels = { top = { left = label.filename(new_path) } },
})
```

Omitted border slots retain their values.
The scrollbar and any scroll percentage labels use the new contents immediately.
All three refresh an enabled scrollbar.
External window and buffer changes also refresh it during redraw.
Use `view:set_scrollbar(opts)` to configure or disable the scrollbar on an existing preview.

Set `scroll = "top"` on `view:set_content()` to reset the cursor and viewport when switching items.
Use `scroll = "keep"` to keep the current row and wrapped row offset where possible.
If the replacement is shorter, the viewport adjusts to the new content.
Omitting `scroll` leaves placement to Neovim.

Pass `language = "lua"` to `preview.open()` or `view:set_content()` to enable Tree-sitter highlighting.
Omit `language` to keep the current highlighter, or use `language = false` to clear highlighting started by the preview.
A missing parser leaves the contents readable as plain text.
An existing external Tree-sitter highlighter stays under the caller's control.

`view:position()` returns the current scroll position when the content overflows.
`view:refresh()` also refreshes the scrollbar and returns that position.
Use the progress value to display a custom label.
Closing the preview releases its auxiliary window and any buffer it owns.

A preview label can also use `label.scroll_percent(opts?)`, which returns
a `{ kind = "scroll_percent", highlight = ... }` table:

```lua
local label = require("base_tools.label")
local border_labels = {
  bottom = { right = label.scroll_percent({ highlight = "Comment" }) },
}
```

The percentage updates when the preview scrolls, changes size, or receives new content.
It is visible on overflow and works independently of the `scrollbar` option.

For `bottom.right`, set `label.scroll_percent({ fallback = "below" })` to show the percentage just below the right edge
when the window has no horizontal bottom border.
It follows external scrolling and resize events and appears only when the content overflows and there is room below.

Use `preview.attach(win, opts?)` when another API creates the float.
The options accept `scrollbar` and `border_labels`.
For example:

```lua
local label = require("base_tools.label")
local view = require("base_tools.preview").attach(win, {
  scrollbar = true,
  border_labels = { bottom = { right = label.scroll_percent({ arrows = true }) } },
})
view:detach()
```

The original caller owns the window, buffer, and local options.
Repeated calls return the current attachment.
Use its setters to update the options.
`view:detach()` removes the preview decorations and restores the original title and footer.
Closing the window also releases the attachment.
`arrows = true` adds indicators for directions with content remaining.

## Scrollbars

```lua
local scrollbar = require("base_tools.scrollbar")
local bar = scrollbar.new({ track_highlight = "FloatBorder", thumb_highlight = "Title" })
local position = bar:update(win)
if position then
  local percent = math.floor(position.progress * 100)
end

bar:close()
```

`scrollbar.position(win)` returns `total`, `visible`, `offset`, and `progress` for a window with content below or above
the viewport.
Sizes and offsets are measured in screen rows, including wrapping and concealment.
`progress` runs from 0 at the top to 1 at the bottom.

`bar:update(win)` returns the same position and draws a one-column scrollbar over the right border or in the gutter
beside a borderless window.
Call it after scrolling, changing the content, or resizing the window.
The scrollbar closes automatically when the target window closes.
A call when the content fits or `bar:close()` also releases the scrollbar window and its buffer.
Position labels and key mappings are handled by the caller.

## Markdown

Use `format = "markdown"` in `preview.open()`, `preview.attach()`, or `view:set_content()` to render documentation.
The preview starts Tree-sitter highlighting, hides code fence rows, and draws thematic breaks at the window width.
The buffer retains the original Markdown.

```lua
view:set_content({
  lines = lines,
  format = "markdown",
  markdown = { rule_highlight = "FloatBorder" },
})
```

Use `language = "markdown"` for syntax highlighting in a source preview. `view:set_format("markdown", opts?)` changes
the presentation of existing contents, and `view:set_format(false)` restores the window's conceal options and clears
the document decorations.
`view:markdown_rows()` returns the hidden delimiter rows and all fenced rows as 1-based sets for custom navigation.

For short strings, `base_tools.markdown.inline` works without a buffer or Tree-sitter.

```lua
local inline = require("base_tools.markdown.inline")
local chunks, spans = inline.parse("Read [**docs**](url) or `help`", {
  base = "Normal",
  groups = { code = "@markup.raw", link = "@markup.link.label", conceal = "Conceal" },
  source = true,
})
```

Chunks contain visible text, a highlight group and an optional style string
formed from `Bold`, `Italic` and `Strike` in that order. With `source = true`,
spans describe the original text using zero-based `row` and byte offsets
`[col, finish)`, plus `hl`, optional `style` and `conceal`. Otherwise spans
are nil. Fenced blocks stay literal. Use `enabled = false` for plain text.

Call `require("base_tools.markdown").conceal_fences(buf, ns)` to hide whole Markdown fence rows using extmarks in
a caller-owned namespace.
The original text remains available to parsers and for copying.
The helper returns two 1-based sets of rows, one for hidden delimiters and one for all lines in fenced blocks.
When the Markdown parser is unavailable, it recognizes simple backtick and tilde fences.

## Development

Run the suite from the repository root with `nvim -l tests/run.lua all`.
The runner discovers Lua scripts under `tests/unit`, `tests/tui` and
`tests/integration`. The default suites are unit and tui. Benchmarks in
`tests/bench` require explicit selection. Each file runs in a fresh editor
with isolated XDG directories and a 90-second deadline. Unix process cleanup
uses `ps` to find workers that started a separate session.

```sh
nvim -l tests/run.lua --list
nvim -l tests/run.lua --check
nvim -l tests/run.lua unit/text
nvim -l tests/run.lua unit --filter "restart and cancel"
nvim -l tests/run.lua all --output /tmp/base-test-results
```

Test progress and results use color on terminals and GitHub Actions.
Set `NO_COLOR=1` to disable it. Local redirected output, saved logs and
JSON results stay plain.

Use a new output directory for logs and `summary.json`. Failures retain
artifacts automatically. `--keep` retains successful runs. `--filter` matches
literal substrings of file names or full test names. Unmatched filters fail.
Use a file selector to avoid evaluating unrelated scripts.

### Running tests in another plugin

From the plugin root, create `tests/` and run the following command to
install or refresh the standalone [bootstrap](lua/base_tools/test/bootstrap.lua).

```sh
nvim -l ../base-tools.nvim/scripts/update-bootstrap.lua .
```

Commit the generated `tests/bootstrap.lua` alongside `tests/run.lua`.
The updater leaves identical copies alone and refuses to replace custom files.
A minimal `tests/run.lua` works even when invoked from outside the plugin root.

```lua
local test = dofile(vim.fs.dirname(arg[0]) .. "/bootstrap.lua")
test.run()
```

The bootstrap derives the root from the script path and includes base-tools.nvim
for every test. Local runs use the sibling checkout or `BASE_TOOLS_PATH`.
With `--remote`, the bootstrap obtains the runner before any imports, so a
fresh CI checkout can run `nvim -l tests/run.lua all --remote` directly.
To pin the runner, set `fixtures["base-tools.nvim"]` with repository
`Jacky-Lzx/base-tools.nvim` and a full revision.

Pass a table to `test.run` to configure `default` suites, `timeouts`
keyed by suite/file in milliseconds, and `fixtures` keyed by sibling name.
Use `"owner/repo"` for a moving GitHub default branch or
`{ repository = "owner/repo", revision = "<40-character SHA>" }` to reproduce
a commit. A table may also specify a local `path`. Add fixture names to
`dependencies` for all files, or to `requires["suite/file"]` for one script.
Use `optional["suite/file"]` to allow a missing local sibling.

For live services or third-party compatibility tests, set
`suites = { "unit", "tui" }` and `explicit_suites = { "acceptance" }` in the
generated bootstrap's configuration. Only an explicit target such as
`acceptance` or `acceptance/server` runs these files. The `--check` option
still validates their syntax. Refresh the generated bootstrap when adding
this option.

Local runs use working copies, including edits, without fetching. The explicit
`fixtures` command installs absent siblings. `--locked` requires full pins and
clean matching checkouts. `--remote` fetches HEAD or the requested commit into
fresh directories, ignores local overrides and reports the full SHAs. Use
`dependencies` instead of local `paths` in remote mode. The bootstrap removes remote
checkouts on success unless `--keep` is set. Failures retain artifacts.

For an existing custom entry point, `require("base_tools.test.runner").run(config)`
still accepts an explicit `root` and local runtime `paths`. A caller that
supplies its own fresh `remote_dir` is responsible for cleaning it up.

### Writing plugin tests

Make the plugin and base-tools available on runtimepath before loading the test
module. No setup or plugin manager is required.

```lua
local test = require("base_tools.test")

test.describe("document", function()
  test.before_each(function(t)
    t:set_env("DOCUMENT_MODE", "test")
  end)

  test.it("opens a temporary file", function(t)
    local file = t:tempfile({ "hello" })
    t:edit(file)
    test.eq("hello", vim.api.nvim_get_current_line())
  end)
end)

test.run()
```

Registration is synchronous. Call `run()` once at the end of each script.
It drains the registry, runs cases in order, reports failures with tracebacks,
and raises after the suite if anything failed. Successful runs return
`{ passed, failed, skipped }`. Use `skip(reason)` in a case or its setup.
Nested groups support `before_all` and `after_all` with a shared group context,
and `before_each` and `after_each` with the case context. Setup runs from
outer to inner, teardown from inner to outer. Each scope runs its deferred
callbacks in reverse order even on failure or skip.

- Compare expected then actual with `eq` (deep), `ne`, or `same_ref`. Other
  assertions include `type(name, value)`, `truthy`, `falsy`, `is_nil`,
  `not_nil`, `contains(str, literal)`, `matches(str, pattern)` and
  `raises(literal, fn)`. All accept an optional final message.
- Use `t:tempdir()`, `t:tempfile(lines?)`, `t:write_file(new_path, lines)`,
  `t:chdir(path)`, `t:buf(lines?, options?)`, `t:win(config?)`, `t:edit(path)`,
  `t:set_option(name, global_value)` and `t:set_env(name, value)` for scoped
  state. Register other cleanup with `t:defer(fn)`. Only tracked changes are
  restored. Use separate processes for tests requiring a fresh editor.
- `t:stub(tbl, key, fn?)` and `t:spy(tbl, key)` return a handle with
  `calls[i]` (arguments with explicit `n`), `:count()` and `:restore()`.
  A spy calls the original. `t:mock_module(name, value)` replaces a loaded module.
- `test.wait(predicate, opts?)` waits for a truthy result.
  `test.eventually(check, opts?)` retries a throwing assertion and reports
  the last error. Options include `timeout` (1000 ms), `interval` (10 ms)
  and `message`. Keep retry callbacks free of side effects.

### Terminal tests

Use `t:ui({width=110, height=30, timeout=5000})` to attach an RGB line grid
to a clean embedded Neovim with the test runtime paths. Optional `cwd` and
`env` configure the child. The context closes it automatically.
Send key notation with `:input("ihello<Esc>")`, resize with `:resize(width, height)`
and run Lua strings or callbacks with `:lua(code, ...)`. Use `:request(method, ...)`
for other RPC calls and `:wait_notification(name)` for child RPC notifications.
Grid updates are asynchronous. Use `:wait_text(text)` or `:wait(predicate, message?)`
before inspecting `:screen()` or `:cell(row, col)` (one-based display coordinates,
returning text, foreground and background). For example:

```lua
local ui = t:ui()
ui:lua("vim.api.nvim_set_hl(0, 'Title', {fg=0x12ab34}); vim.api.nvim_echo({{'Hello','Title'}},false,{})")
ui:wait_text("Hello")
ui:assert_text_color("Hello", { foreground = 0x12ab34 })
```

Use `t:terminal({width=110, height=30})` for a real PTY. Send literal bytes
with `:type(text)` and a single terminal key with `:press(key)` (arrows,
Enter as `<CR>`, Escape, Tab, Backspace, F6 and Ctrl-letter combinations).
Read the running editor over RPC with `:eval(expr)`, `:command(cmd)`,
`:lua(code, ...)` or `:screen()`. Synchronize with
`:wait_mode(mode)`, `:wait_text(text)` or `:wait(predicate, message)`.
Use `:resize(cols, rows)`,
`:close()` and `:restart(opts?)` to exercise terminal and editor lifecycle.
Options include `cwd`, `env`, `args`, startup Lua `init` and `timeout` in ms.

Both `init` and `:lua` accept Lua source strings or functions. Functions can
capture [serializable values](#lua-value-transfer). Each call copies its
captures into the child. Changes stay in the child and globals resolve there.
Pass explicit arguments to `:lua` as usual. Avoid capturing test contexts,
terminal handles or C functions.

```lua
local prefix = "hello"
local term = t:terminal({
  init = function() vim.g.greeting = prefix end,
})
local suffix = "!"
local result = term:lua(function(name)
  return vim.g.greeting .. " " .. name .. suffix
end, "Neovim")
test.eq("hello Neovim!", result)
```

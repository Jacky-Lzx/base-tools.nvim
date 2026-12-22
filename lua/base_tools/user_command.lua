require("base_tools")

local Context = require("base_tools.context")

local M = {}
local api = vim.api

--- Ex command text or a Lua handler receiving Neovim's command arguments.
---@alias base_tools.UserCommandCallback string|fun(args: vim.api.keyset.create_user_command.command_args)

--- Tuple of command name, handler and optional Neovim command options.
---@alias base_tools.UserCommandDefinition [string, base_tools.UserCommandCallback, vim.api.keyset.user_command?]

--- Removes the corresponding registration while it still belongs to the registry.
---@alias base_tools.UserCommandCleanup fun()

local owners = setmetatable({}, { __mode = "k" })
local wipeout

local function snapshot(buffer)
  return buffer and api.nvim_buf_get_commands(buffer, {}) or api.nvim_get_commands({})
end

local function check_owner(name, existing, previous, check)
  if existing and not (previous and vim.deep_equal(existing, previous)) then
    check(false, "Command already exists: " .. name)
  end
end

local function install(name, callback, opts, buffer, replace, on_error)
  opts = vim.tbl_extend("force", {}, opts or {}, { force = replace })
  local action = callback

  -- Give each registration its own Lua callback identity.
  if type(callback) == "function" then
    action = function(args)
      if not on_error then
        return callback(args)
      end

      local ok, result = pcall(callback, args)
      if ok then
        return result
      end
      return on_error(result, name, args)
    end
  end

  if buffer then
    api.nvim_buf_create_user_command(buffer, name, action, opts)
  else
    api.nvim_create_user_command(name, action, opts)
  end
end

local function remove_if_current(name, buffer, installed)
  if not installed or (buffer and not api.nvim_buf_is_valid(buffer)) then
    return false
  end

  if not vim.deep_equal(snapshot(buffer)[name], installed) then
    return false
  end

  if buffer then
    api.nvim_buf_del_user_command(buffer, name)
  else
    api.nvim_del_user_command(name)
  end
  return true
end

---@class base_tools.UserCommandContext
---@field lead string Current argument prefix from Neovim.
---@field line string Full command line.
---@field cursor integer Byte position of the cursor.
---@field args string[] Completed arguments after the action name.
---@field index integer Position of the argument being completed, starting at 1.

---@alias base_tools.UserCommandCompleter fun(ctx: base_tools.UserCommandContext): string[]
---@alias base_tools.UserCommandProvider string|string[]|base_tools.UserCommandCompleter

---@class base_tools.UserCommandAction
---@field name string
---@field run fun(args: vim.api.keyset.create_user_command.command_args)
---@field nargs? 0|1|"?"|"*"|"+" Number of arguments following the action.
---@field complete? base_tools.UserCommandCompleter|table<integer, base_tools.UserCommandProvider> One function for all positions or providers by position.
---@field menu? false|base_tools.UserCommandActionMenu|base_tools.UserCommandActionMenu[] Generated menu entries.

---@class base_tools.UserCommandActionMenu
---@field id? string Defaults to the action name.
---@field name? string Display name for a custom picker.
---@field label? string Defaults to the action name.
---@field run? fun() Runs on selection. Defaults to filling the command line.

---@class base_tools.UserCommandMenuItem
---@field id string
---@field name? string Display name for a custom picker.
---@field label string
---@field run fun()

---@class base_tools.UserCommandMenu
---@field prompt? string
---@field items? fun(defaults: base_tools.UserCommandMenuItem[]): base_tools.UserCommandMenuItem[]
---@field select? fun(items: base_tools.UserCommandMenuItem[], opts: vim.ui.select.Opts, on_choice: fun(item: base_tools.UserCommandMenuItem|nil, index: integer|nil)) Defaults to select_menu().

---@class base_tools.UserCommandGroup
---@field actions base_tools.UserCommandAction[] Actions in completion order.
---@field default? string Action to run when the command has no arguments.
---@field on_unknown? fun(args: vim.api.keyset.create_user_command.command_args)
---@field menu? boolean|base_tools.UserCommandMenu

local argument_limits = {
  [0] = { 0, 0 },
  [1] = { 1, 1 },
  ["?"] = { 0, 1 },
  ["*"] = { 0, math.huge },
  ["+"] = { 1, math.huge },
}

---Return the original argument text after a command group's action name.
---Preserve spaces and backslashes within the argument text.
---@param args vim.api.keyset.create_user_command.command_args
---@return string? arguments
function M.raw_tail(args)
  local tail = args.args:match("^%s*%S+%s+(.*)$")
  return tail ~= "" and tail or nil
end

---Filter literal completion candidates according to 'wildoptions'.
---@param candidates string[]
---@param lead string Current argument prefix from Neovim.
---@return string[]
function M.match_candidates(candidates, lead)
  if lead == "" then
    return candidates
  end
  if vim.tbl_contains(vim.opt.wildoptions:get(), "fuzzy") then
    return vim.fn.matchfuzzy(candidates, lead)
  end
  return vim.tbl_filter(function(value)
    return vim.startswith(value, lead)
  end, candidates)
end

--- Resolve the optional command picker only when a menu opens.
---@param items {id:string, label:string, name?:string}[]
---@param opts vim.ui.select.Opts
---@param on_choice function
---@param fallback? function Defaults to the current vim.ui.select.
function M.select_menu(items, opts, on_choice, fallback)
  local ok, adapter = pcall(require, "selection_tools.command_menu")
  local select = ok and type(adapter) == "function" and adapter or fallback or vim.ui.select
  return select(items, opts, on_choice)
end

local function command_menu(name, spec, escape_candidate, check)
  local menu = spec.menu == true and {} or spec.menu
  check(type(menu) == "table", "Command group menu must be a boolean or table")
  check(menu.prompt == nil or type(menu.prompt) == "string", "Expected a command menu prompt")
  check(menu.items == nil or type(menu.items) == "function", "Expected a command menu items provider")
  check(menu.select == nil or type(menu.select) == "function", "Expected a command menu selector")

  local defaults, ids = {}, {}
  for _, action in ipairs(spec.actions) do
    if action.menu ~= false then
      local entries = action.menu or {}
      check(type(entries) == "table", "Invalid menu for " .. action.name)
      if action.menu == nil or not vim.islist(entries) then
        entries = { entries }
      end
      local keys = ":" .. name .. " " .. escape_candidate(action.name) .. " "
      local function fill_command_line()
        api.nvim_feedkeys(keys, "n", true)
      end
      for _, entry in ipairs(entries) do
        check(type(entry) == "table", "Invalid menu entry for " .. action.name)
        local id = entry.id or action.name
        check(type(id) == "string" and id ~= "", "Expected a menu entry ID")
        check(not ids[id], "Duplicate menu entry: " .. id)
        check(entry.name == nil or type(entry.name) == "string", "Expected a menu entry name")
        check(entry.label == nil or type(entry.label) == "string", "Expected a menu entry label")
        check(entry.run == nil or type(entry.run) == "function", "Expected a menu entry handler")
        ids[id] = true
        defaults[#defaults + 1] = {
          id = id,
          name = entry.name,
          label = entry.label or action.name,
          run = entry.run or fill_command_line,
        }
      end
    end
  end

  return function()
    local win = api.nvim_get_current_win()
    local items = vim.deepcopy(defaults)
    if menu.items then
      items = menu.items(items)
    end

    if #items == 0 then
      return
    end

    local select = menu.select or M.select_menu
    select(items, {
      prompt = menu.prompt or name,
      format_item = function(item)
        return item.label
      end,
    }, function(item)
      if item and api.nvim_win_is_valid(win) then
        if api.nvim_get_current_win() ~= win then
          api.nvim_set_current_win(win)
        end

        item.run()
      end
    end)
  end
end

---@class base_tools.UserCommandGroupOptions: vim.api.keyset.user_command
---@field context? base_tools.Context

--- Build a command definition for use with a registry's create_many().
---@param name string
---@param spec base_tools.UserCommandGroup
---@param opts? base_tools.UserCommandGroupOptions
---@return base_tools.UserCommandDefinition
function M.group(name, spec, opts)
  local context = opts and opts.context
  local check = Context.checker(context, "user_command.group")
  check(
    type(spec) == "table" and type(spec.actions) == "table" and vim.islist(spec.actions),
    "Command group actions must be a list"
  )

  spec = vim.deepcopy(spec)
  local options = vim.tbl_extend("force", { nargs = "*" }, opts or {})
  options.context = nil
  check(options.nargs == "*" or options.nargs == "+", "Command groups require nargs=* or nargs=+")

  local escapes = options.bar and '[ \t\\|"]' or "[ \t\\]"
  local function escape_candidate(value)
    -- User command fargs unescapes separators and backslashes.
    return (value:gsub(escapes, "\\%0"))
  end

  local actions, names = {}, {}
  for _, action in ipairs(spec.actions) do
    check(
      type(action) == "table" and type(action.name) == "string" and action.name:match("^%S+$"),
      "Expected a subcommand name"
    )
    check(type(action.run) == "function", "Expected a handler for " .. action.name)
    check(action.nargs == nil or argument_limits[action.nargs], "Invalid nargs for " .. action.name)
    check(
      action.complete == nil or type(action.complete) == "function" or type(action.complete) == "table",
      "Expected a completion function or providers by position"
    )
    check(not actions[action.name], "Duplicate action: " .. action.name)

    actions[action.name] = action
    names[#names + 1] = escape_candidate(action.name)
  end

  if spec.menu then
    check(not actions.menu, "The generated menu conflicts with a menu action")
    actions.menu = { run = command_menu(name, spec, escape_candidate, check) }
    names[#names + 1] = "menu"
  end

  check(spec.default == nil or actions[spec.default], "Unknown default action: " .. tostring(spec.default))
  check(spec.on_unknown == nil or type(spec.on_unknown) == "function", "Expected an unknown action handler")

  options.complete = function(lead, line, cursor)
    -- Leave only completed words before the cursor for Neovim's Ex parser.
    local ok, parsed = pcall(api.nvim_parse_cmd, line:sub(1, cursor - #lead), {})
    while ok and parsed.nextcmd ~= "" do
      ok, parsed = pcall(api.nvim_parse_cmd, parsed.nextcmd, {})
    end

    if not ok or parsed.cmd ~= name then
      return {}
    end

    local args = parsed.args
    local index = #args
    if index == 0 then
      return M.match_candidates(names, lead)
    end

    local action = actions[args[1]]
    local limits = action and argument_limits[action.nargs]
    if limits and index > limits[2] then
      return {}
    end
    local complete = action and action.complete
    local provider = type(complete) == "function" and complete or (complete and complete[index])
    if not provider then
      return {}
    end

    local native = type(provider) == "string"
    local candidates = provider
    if native then
      candidates = vim.fn.getcompletion(lead, provider, true)
    elseif type(provider) == "function" then
      candidates =
        provider({ lead = lead, line = line, cursor = cursor, args = vim.list_slice(args, 2), index = index })
    end

    local values = vim.tbl_map(escape_candidate, candidates)

    return native and values or M.match_candidates(values, lead)
  end

  local function run(args)
    local action_name = args.fargs[1] or spec.default
    local action = actions[action_name]
    if action then
      local limits = argument_limits[action.nargs]
      if limits then
        local count = args.fargs[1] and #args.fargs - 1 or 0
        Context.check(
          context,
          "user_command.run",
          count >= limits[1] and count <= limits[2],
          "Wrong number of arguments for " .. name .. " " .. action_name
        )
      end
      return action.run(args)
    end

    if spec.on_unknown then
      return spec.on_unknown(args)
    end

    local message = action_name and ("Unknown subcommand %q for :%s."):format(action_name, name)
      or ("Missing subcommand for :%s."):format(name)
    if #names > 0 then
      message = message .. " Available subcommands: " .. table.concat(names, ", ") .. "."
    end
    api.nvim_echo({ { Context.format(context, "user_command.run", message) } }, true, { err = true })
  end

  return { name, run, options }
end

---@alias base_tools.UserCommandErrorHandler fun(err: any, name: string, args: vim.api.keyset.create_user_command.command_args)
---@class base_tools.UserCommandRegistryOptions
---@field context? base_tools.Context
---@field on_error? base_tools.UserCommandErrorHandler Receives exceptions from registered Lua callbacks.

--- Create an isolated registry for a consumer's global and buffer-local commands.
---@param opts? base_tools.UserCommandRegistryOptions
---@return base_tools.UserCommandRegistry
function M.new(opts)
  opts = opts or {}
  local context, on_error = opts.context, opts.on_error
  Context.check(
    context,
    "user_command.new",
    on_error == nil or type(on_error) == "function",
    "Expected an error handler"
  )
  ---@class base_tools.UserCommandRegistry
  local registry = {}
  local owned = {}
  owners[owned] = true
  if not wipeout then
    wipeout = api.nvim_create_autocmd("BufWipeout", {
      callback = function(event)
        for commands in pairs(owners) do
          commands[event.buf] = nil
        end
      end,
    })
  end

  local function remember(name, buffer, installed)
    local scope = buffer or 0
    owned[scope][name] = installed

    return function()
      local commands = owned[scope]
      if commands and commands[name] == installed and remove_if_current(name, buffer, installed) then
        commands[name] = nil
      end
    end
  end

  --- Register a command or replace the registry's existing definition.
  ---@param name string User command name starting with an uppercase letter.
  ---@param callback base_tools.UserCommandCallback
  ---@param opts? vim.api.keyset.user_command Neovim command options. Ownership controls `force`.
  ---@param buffer? integer Buffer number, `0` for the current buffer, or omitted for global scope.
  ---@return base_tools.UserCommandCleanup cleanup
  function registry.create(name, callback, opts, buffer)
    local operation = "user_command.create"
    local check = Context.checker(context, operation)
    if buffer == 0 then
      buffer = api.nvim_get_current_buf()
    end

    local scope = buffer or 0
    owned[scope] = owned[scope] or {}
    local existing = Context.call(context, operation, snapshot, buffer)[name]
    check_owner(name, existing, owned[scope][name], check)
    Context.call(context, operation, install, name, callback, opts, buffer, existing ~= nil, on_error)
    return remember(name, buffer, snapshot(buffer)[name])
  end

  --- Register an ordered group of subcommands with positional completion.
  ---@param name string
  ---@param spec base_tools.UserCommandGroup
  ---@param opts? vim.api.keyset.user_command
  ---@param buffer? integer
  ---@return base_tools.UserCommandCleanup
  function registry.create_group(name, spec, opts, buffer)
    if context then
      opts = vim.tbl_extend("force", {}, opts or {}, { context = context })
    end
    local definition = M.group(name, spec, opts)
    return registry.create(definition[1], definition[2], definition[3], buffer)
  end

  --- Register a batch in one scope using shared command snapshots.
  --- Checks duplicate names and ownership conflicts before installing any command.
  --- Successful registrations keep their ownership if a later registration fails.
  ---@param definitions base_tools.UserCommandDefinition[] Ordered command definitions.
  ---@param buffer? integer Buffer number, `0` for the current buffer, or omitted for global scope.
  ---@return base_tools.UserCommandCleanup[] cleanups Cleanup functions in definition order.
  function registry.create_many(definitions, buffer)
    if #definitions == 0 then
      return {}
    end

    if buffer == 0 then
      buffer = api.nvim_get_current_buf()
    end

    local scope = buffer or 0
    owned[scope] = owned[scope] or {}
    local operation = "user_command.create_many"
    local check = Context.checker(context, operation)
    local before, seen = Context.call(context, operation, snapshot, buffer), {}
    for _, definition in ipairs(definitions) do
      local name = definition[1]
      check(not seen[name], "Duplicate command in batch: " .. name)
      seen[name] = true
      check_owner(name, before[name], owned[scope][name], check)
    end

    local count = 0
    local ok, err = pcall(function()
      for i, definition in ipairs(definitions) do
        local name, callback, opts = definition[1], definition[2], definition[3]
        install(name, callback, opts, buffer, before[name] ~= nil, on_error)
        count = i
      end
    end)

    local cleanups = {}
    if count > 0 then
      -- Keep ownership of commands created before a later registration failed.
      local after = snapshot(buffer)
      for i = 1, count do
        local name = definitions[i][1]
        cleanups[i] = remember(name, buffer, after[name])
      end
    end

    if not ok then
      error(Context.format(context, operation, err), 0)
    end

    return cleanups
  end

  --- Delete a command whose current definition is owned by this registry.
  ---@param name string
  ---@param buffer? integer Buffer number, `0` for the current buffer, or omitted for global scope.
  function registry.delete(name, buffer)
    if buffer == 0 then
      buffer = api.nvim_get_current_buf()
    end

    local commands = owned[buffer or 0]
    if commands then
      Context.call(context, "user_command.delete", remove_if_current, name, buffer, commands[name])
      commands[name] = nil
    end
  end

  return registry
end

return M

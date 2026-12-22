vim.opt.rtp:prepend(vim.fn.getcwd())
local test = require("base_tools.test")
local commands = require("base_tools.user_command")
local api = vim.api

test.it("base-tools command groups expose the original argument tail", function()
  local name = "BaseToolsRawTailFixture"
  local tail
  local cleanup = commands.new().create_group(name, {
    actions = {
      {
        name = "open",
        run = function(args)
          tail = commands.raw_tail(args)
        end,
      },
    },
  })
  vim.cmd(name .. [[ open   name  with\ spaces and\\slashes]])
  test.eq([[name  with\ spaces and\\slashes]], tail)
  vim.cmd(name .. " open")
  test.eq(nil, tail)
  test.eq(nil, commands.raw_tail({ args = "open  \t" }))
  cleanup()
end)

test.it("base-tools matches literal command completion candidates", function()
  local candidates = { "backlinks", "follow_link", "link", "search" }
  local wildoptions = vim.o.wildoptions
  vim.o.wildoptions = ""
  local empty = commands.match_candidates(candidates, "")
  local prefix = commands.match_candidates(candidates, "link")
  vim.o.wildoptions = "fuzzy"
  local fuzzy = commands.match_candidates(candidates, "link")
  local missing = commands.match_candidates(candidates, "zzz")
  vim.o.wildoptions = wildoptions

  test.eq(candidates, empty)
  test.eq({ "link" }, prefix)
  test.eq({ "link", "follow_link", "backlinks" }, fuzzy)
  test.eq({}, missing)
end)

test.it("base-tools user command registries isolate global and buffer ownership", function()
  local first, second = commands.new(), commands.new()
  local name = "BaseToolsOwnedCommandFixture"
  local buffer = api.nvim_create_buf(false, true)
  local calls = {}

  local stale = first.create(name, function()
    calls[#calls + 1] = "old"
  end, { desc = "fixture" })
  local cleanup = first.create(name, function(args)
    calls[#calls + 1] = args.args
  end, { nargs = 1, desc = "fixture" })
  stale()
  local ok, err = pcall(second.create, name, function() end, { force = true })
  assert(not ok and tostring(err):find("Command already exists", 1, true))

  local local_cleanup = second.create(name, function()
    calls[#calls + 1] = "buffer"
  end, {}, buffer)
  api.nvim_buf_call(buffer, function()
    vim.cmd(name)
  end)
  first.delete(name, buffer)
  assert(api.nvim_buf_get_commands(buffer, {})[name])
  vim.cmd(name .. " fresh")
  test.eq({ "buffer", "fresh" }, calls)

  api.nvim_del_user_command(name)
  second.create(name, function()
    calls[#calls + 1] = "other owner"
  end, { desc = "fixture" })
  cleanup()
  first.delete(name)
  vim.cmd(name)
  test.eq({ "buffer", "fresh", "other owner" }, calls)

  api.nvim_buf_delete(buffer, { force = true })
  local_cleanup()
  second.delete(name)
  test.eq(nil, api.nvim_get_commands({})[name])
end)

test.it("base-tools batch shares snapshots and cleanup checks ownership once", function()
  local registry = commands.new()
  local get_commands = api.nvim_get_commands
  local snapshots = 0
  api.nvim_get_commands = function(opts)
    snapshots = snapshots + 1
    return get_commands(opts)
  end

  local first, second = "BaseToolsBatchFirst", "BaseToolsBatchSecond"
  local callback = function() end
  local cleanups = registry.create_many({ { first, callback }, { second, callback } })
  local registration_snapshots = snapshots
  cleanups[1]()
  local cleanup_snapshots = snapshots - registration_snapshots
  api.nvim_get_commands = get_commands

  test.eq(2, registration_snapshots)
  test.eq(1, cleanup_snapshots)
  test.eq(nil, get_commands({})[first])
  assert(get_commands({})[second])
  local replace = registry.create(second, callback, { desc = "new registration" })
  cleanups[2]()
  local current = get_commands({})[second]
  -- Neovim 0.12 reports Lua command descriptions in definition, 0.13 in desc.
  test.eq("new registration", current.desc or current.definition)
  replace()

  local buffer = api.nvim_create_buf(false, true)
  local local_cleanups = api.nvim_buf_call(buffer, function()
    return registry.create_many({ { first, callback }, { second, callback } }, 0)
  end)
  assert(api.nvim_buf_get_commands(buffer, {})[first])
  local_cleanups[2]()
  test.eq(nil, api.nvim_buf_get_commands(buffer, {})[second])
  api.nvim_buf_delete(buffer, { force = true })
  local_cleanups[1]()
end)

test.it("base-tools batch checks conflicts and retains successful registrations on error", function()
  local registry = commands.new()
  local first, foreign = "BaseToolsBatchValid", "BaseToolsBatchForeign"
  local callback = function() end
  api.nvim_create_user_command(foreign, callback, {})
  local previous = api.nvim_get_commands({})[foreign]

  local ok, err = pcall(registry.create_many, { { first, callback }, { foreign, callback, { force = true } } })
  assert(not ok and tostring(err):find("Command already exists", 1, true))
  test.eq(previous, api.nvim_get_commands({})[foreign])
  test.eq(nil, api.nvim_get_commands({})[first])

  ok, err = pcall(registry.create_many, { { first, callback }, { first, callback } })
  assert(not ok and tostring(err):find("Duplicate command in batch", 1, true))
  test.eq(nil, api.nvim_get_commands({})[first])

  ok = pcall(registry.create_many, { { first, callback }, { "BaseToolsBatchInvalid", callback, { nargs = 2 } } })
  assert(not ok and api.nvim_get_commands({})[first])
  registry.delete(first)
  test.eq(nil, api.nvim_get_commands({})[first])
  api.nvim_del_user_command(foreign)
end)

test.it("base-tools command groups dispatch actions and complete by argument position", function()
  local registry = commands.new()
  local calls, request = {}
  local function run(args)
    calls[#calls + 1] = args
  end
  local name = "BaseToolsGroupFixture"
  local spec = {
    default = "info",
    actions = {
      { name = "info", run = run },
      {
        name = "compare",
        run = run,
        complete = {
          { "中文 one", "second" },
          function(ctx)
            request = ctx
            return { "origin/main", "origin/topic" }
          end,
        },
      },
    },
  }
  local opts = { range = true, bang = true, bar = true }
  local cleanup = registry.create_group(name, spec, opts)
  assert(not opts.complete and not opts.nargs)
  vim.cmd(name)
  test.eq({}, calls[1].fargs)
  vim.cmd(name .. [[! compare 中文\ one origin/main]])
  test.eq({ "compare", "中文 one", "origin/main" }, calls[2].fargs)
  test.eq(true, calls[2].bang)

  local previous_wildoptions = vim.o.wildoptions
  vim.o.wildoptions = ""
  local function complete(line)
    return vim.fn.getcompletion(line, "cmdline", true)
  end
  test.eq({ "info", "compare" }, complete(name .. " "))
  test.eq({ "compare" }, complete("set number | silent 1,2BaseToolsGroupF! co"))
  test.eq({ [[中文\ one]] }, complete(name .. [[ compare 中文\ o]]))
  local prefix = name .. [[ compare 中文\ one origin/m]]
  local line = prefix .. " suffix"
  local definition = commands.group(name, spec, opts)
  test.eq({ "origin/main" }, definition[3].complete("origin/m", line, #prefix))
  test.eq({ "中文 one" }, request.args)
  test.eq({ "origin/m", line, #prefix, 2 }, { request.lead, request.line, request.cursor, request.index })
  test.eq({}, complete(name .. " compare second origin/main "))
  test.eq({}, complete(name .. " unknown "))
  local ok, err = pcall(api.nvim_command, name .. " unknown | let g:base_tools_command_continued = 1")
  test.eq(false, ok)
  test.eq('Vim:Unknown subcommand "unknown" for :BaseToolsGroupFixture. Available subcommands: info, compare.', err)
  test.eq(nil, vim.g.base_tools_command_continued)
  vim.o.wildoptions = "fuzzy"
  test.eq({ "compare" }, complete(name .. " cmp"))
  vim.o.wildoptions = previous_wildoptions

  local duplicate = { actions = { spec.actions[1], spec.actions[1] } }
  assert(not pcall(registry.create_group, name, duplicate))
  test.eq({}, complete(name .. " info "))
  cleanup()
  test.eq(0, vim.fn.exists(":" .. name))
end)

test.it("command groups reuse a completion function across argument positions", function()
  local name = "BaseToolsSharedCompletion"
  local requests = {}
  local cleanup = commands.new().create_group(name, {
    actions = {
      {
        name = "install",
        nargs = "*",
        run = function() end,
        complete = function(ctx)
          requests[#requests + 1] = { ctx.index, ctx.args, ctx.lead }
          return { "alpha", "beta", "gamma" }
        end,
      },
    },
  })
  test.eq({ "alpha" }, vim.fn.getcompletion(name .. " install al", "cmdline"))
  test.eq({ "gamma" }, vim.fn.getcompletion(name .. " install alpha beta ga", "cmdline"))
  test.eq({ { 1, {}, "al" }, { 3, { "alpha", "beta" }, "ga" } }, requests)
  cleanup()
end)

test.it("base-tools command groups delegate native path completion in a batch", function()
  local registry = commands.new()
  local folder = vim.fn.tempname()
  vim.fn.mkdir(folder)
  local path = folder .. '/file #中文|"name'
  vim.fn.writefile({}, path)
  local name = "BaseToolsGroupExport"
  local received
  local definition = commands.group(name, {
    actions = {
      {
        name = "export",
        run = function(args)
          received = args.fargs[2]
        end,
        complete = { "file" },
      },
    },
  }, { nargs = "+", bar = true })
  local buffer = api.nvim_create_buf(false, true)
  local cleanups = registry.create_many({ definition }, buffer)
  api.nvim_buf_call(buffer, function()
    local items = vim.fn.getcompletion(name .. " export " .. folder .. "/file", "cmdline", true)
    test.eq(1, #items)
    vim.cmd(name .. " export " .. items[1])
    test.eq(path, received)
  end)
  cleanups[1]()
  test.eq(nil, api.nvim_buf_get_commands(buffer, {})[name])
  api.nvim_buf_delete(buffer, { force = true })
  vim.fn.delete(folder, "rf")
end)

test.it("base-tools command groups generate a menu and support overriding items", function(t)
  local module = "selection_tools.command_menu"
  local probes = 0
  t:stub(package.preload, module, function()
    probes = probes + 1
    error("optional module unavailable")
  end)
  local registry = commands.new()
  local name = "BaseToolsMenuFixture"
  local spec = {
    default = "menu",
    menu = true,
    actions = {
      { name = "status", run = function() end },
      { name = "export", run = function() end, complete = { "file" } },
    },
  }
  local select, feedkeys = vim.ui.select, api.nvim_feedkeys
  local items, format, prompt, choose, fed
  local function record(choices, opts, on_choice)
    items, format, prompt, choose = choices, opts.format_item, opts.prompt, on_choice
  end
  vim.ui.select = record
  api.nvim_feedkeys = function(keys, mode, escape)
    test.eq({ "n", true }, { mode, escape })
    fed = keys
  end

  registry.create_group(name, spec)
  test.eq({ "menu" }, vim.fn.getcompletion(name .. " men", "cmdline", true))
  test.eq(0, probes)
  vim.cmd(name)
  test.eq(1, probes)
  test.eq(name, prompt)
  test.eq({ "status", "export" }, vim.tbl_map(format, items))
  choose(nil)
  test.eq(nil, fed)
  choose(items[2])
  test.eq(":" .. name .. " export ", fed)

  local selected, first_win = nil, api.nvim_get_current_win()
  local custom_calls = 0
  vim.ui.select = function()
    error("custom command menu should bypass vim.ui.select")
  end
  local adapter_calls = 0
  t:stub(package.loaded, module, function(...)
    adapter_calls = adapter_calls + 1
    record(...)
  end)
  vim.cmd(name .. " menu")
  test.eq(1, adapter_calls)
  spec.menu = {
    prompt = "Custom actions",
    select = function(...)
      custom_calls = custom_calls + 1
      record(...)
    end,
    items = function(defaults)
      test.eq("status", defaults[1].id)
      test.eq("export", defaults[2].label)
      defaults[2].label = "Export file"
      return {
        defaults[2],
        {
          id = "inspect",
          label = "Inspect",
          run = function()
            selected = api.nvim_get_current_win()
          end,
        },
      }
    end,
  }
  local cleanup = registry.create_group(name, spec)
  local ok, err = pcall(api.nvim_command, name .. " unknown")
  test.eq(false, ok)
  test.eq(
    'Vim:Unknown subcommand "unknown" for :BaseToolsMenuFixture. Available subcommands: status, export, menu.',
    err
  )
  vim.cmd(name .. " menu")
  test.eq("Custom actions", prompt)
  test.eq({ "Export file", "Inspect" }, vim.tbl_map(format, items))
  vim.cmd(name .. " menu")
  local other = api.nvim_open_win(api.nvim_get_current_buf(), true, { split = "right" })
  choose(items[2])
  test.eq(first_win, selected)
  test.eq(2, custom_calls)
  test.eq(1, adapter_calls)
  api.nvim_win_close(other, true)

  spec.actions[#spec.actions + 1] = { name = "menu", run = function() end }
  assert(not pcall(registry.create_group, name, spec), "Synthetic and explicit menu actions must not collide")
  cleanup()
  vim.ui.select, api.nvim_feedkeys = select, feedkeys
end)

test.it("base-tools generates action menu labels, variants and visibility", function()
  local registry = commands.new()
  local name = "BaseToolsActionMenuFixture"
  local items, choose, fed, ran
  local feedkeys = api.nvim_feedkeys
  api.nvim_feedkeys = function(keys)
    fed = keys
  end
  local cleanup = registry.create_group(name, {
    default = "menu",
    menu = {
      select = function(entries, _, callback)
        items, choose = entries, callback
      end,
    },
    actions = {
      { name = "prefill", run = function() end, menu = { label = "Fill command line" } },
      {
        name = "action",
        run = function()
          ran = "command"
        end,
        menu = {
          {
            id = "one",
            label = "First choice",
            run = function()
              ran = "one"
            end,
          },
          {
            id = "two",
            name = "action two",
            label = "Second choice",
            run = function()
              ran = "two"
            end,
          },
        },
      },
      {
        name = "hidden",
        run = function()
          ran = "hidden"
        end,
        menu = false,
      },
    },
  })
  vim.cmd(name)
  test.eq(
    { "prefill", "one", "two" },
    vim.tbl_map(function(item)
      return item.id
    end, items)
  )
  test.eq("Fill command line", items[1].label)
  test.eq("action two", items[3].name)
  choose(items[1])
  test.eq(":" .. name .. " prefill ", fed)
  choose(items[3])
  test.eq("two", ran)
  vim.cmd(name .. " action")
  test.eq("command", ran)
  test.eq({ "hidden" }, vim.fn.getcompletion(name .. " hid", "cmdline"))
  vim.cmd(name .. " hidden")
  test.eq("hidden", ran)
  cleanup()
  api.nvim_feedkeys = feedkeys
end)

test.it("base-tools registries can handle exceptions from Lua commands and subcommands", function()
  local context = require("base_tools.context").new("command-fixture.nvim")
  local problem = {}
  local errors = {}
  local registry = commands.new({
    context = context,
    on_error = function(err, name, args)
      assert(err == problem)
      errors[#errors + 1] = { name, args.args, args.bang }
    end,
  })
  local function fail()
    error(problem, 0)
  end

  local single = "BaseToolsErrorSingle"
  local group = "BaseToolsErrorGroup"
  local clear_single = registry.create(single, fail, { nargs = "?", bang = true })
  local cleanups = registry.create_many({
    commands.group(group, {
      actions = {
        { name = "run", run = fail },
        {
          name = "skip",
          run = function()
            return nil, "ordinary return"
          end,
        },
      },
    }, { context = context }),
  })
  vim.cmd(single .. "! two words")
  vim.cmd(group .. " run")
  vim.cmd(group .. " skip")
  test.eq({ { single, "two words", true }, { group, "run", false } }, errors)

  cleanups[1]()
  clear_single()
  local clear_unhandled = commands.new({ context = context }).create(single, function()
    error("unhandled callback", 0)
  end)
  local ok, err = pcall(vim.cmd, single)
  assert(not ok and tostring(err):find("unhandled callback", 1, true))
  clear_unhandled()
end)

test.it("base-tools command actions limit arguments and completion independently", function()
  local registry = commands.new()
  local name = "BaseToolsArityFixture"
  local last
  local function run(args)
    last = args.fargs
  end
  local cleanup = registry.create_group(name, {
    default = "info",
    actions = {
      { name = "info", run = run, nargs = 0, complete = { { "unused" } } },
      { name = "get", run = run, nargs = 1, complete = { { "first" }, { "second" } } },
      { name = "find", run = run, nargs = "?" },
      { name = "list", run = run, nargs = "+" },
      { name = "all", run = run, nargs = "*" },
    },
  })
  vim.cmd(name)
  test.eq({}, last)
  vim.cmd(name .. [[ get a\ b]])
  test.eq({ "get", "a b" }, last)
  for _, args in ipairs({ "info extra", "get", "get one two", "find one two", "list" }) do
    local ok, err = pcall(vim.cmd, name .. " " .. args)
    test.eq(false, ok)
    assert(tostring(err):find("Wrong number of arguments", 1, true))
  end
  for _, args in ipairs({ "find", "find one", "list one two", "all", "all one two" }) do
    vim.cmd(name .. " " .. args)
    test.eq(vim.split(args, " "), last)
  end
  test.eq({}, vim.fn.getcompletion(name .. " info ", "cmdline", true))
  test.eq({ "first" }, vim.fn.getcompletion(name .. " get ", "cmdline", true))
  test.eq({}, vim.fn.getcompletion(name .. " get first ", "cmdline", true))
  test.eq(false, pcall(registry.create_group, name, { actions = { { name = "bad", run = run, nargs = 2 } } }))
  cleanup()
end)

test.run()

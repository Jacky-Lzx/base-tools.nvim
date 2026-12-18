vim.opt.rtp:prepend(vim.fn.getcwd())
local test = require("base_tools.test")
local api = vim.api
local select_window = require("base_tools.select")

local function press(key)
  assert(vim.fn.maparg(key, "n", false, true).callback)()
end

test.it("selection keeps its prompt and returns the chosen index after closing", function()
  local origin = api.nvim_get_current_win()
  local result
  local handle = select_window.open({
    prompt = "Delete this file?",
    title = "Confirm",
    choices = { { label = "Yes", key = "y" }, { label = "No", key = "n" } },
    default = 2,
  }, function(index)
    test.eq(origin, api.nvim_get_current_win())
    result = index
  end)

  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local before = api.nvim_buf_get_lines(buf, 0, -1, false)
  test.eq(false, vim.bo[buf].modifiable)
  assert(table.concat(before, "\n"):find("Delete this file?", 1, true))
  assert(not table.concat(before):find("(y)", 1, true))
  local default_column = api.nvim_win_get_cursor(win)[2]
  press("<Left>")
  assert(api.nvim_win_get_cursor(win)[2] < default_column)
  press("<Right>")
  test.eq(default_column, api.nvim_win_get_cursor(win)[2])
  test.eq(before, api.nvim_buf_get_lines(buf, 0, -1, false))
  press("<CR>")
  test.eq(2, result)
  assert(not api.nvim_win_is_valid(win) and not api.nvim_buf_is_valid(buf))
  handle.cancel()
  test.eq(2, result)
end)

test.it("selection cancels once on focus loss, native close and explicit cancellation", function()
  local origin = api.nvim_get_current_win()
  for _, action in ipairs({ "focus", "window", "escape", "handle" }) do
    local calls = 0
    local handle = select_window.open({ prompt = "Continue?", choices = { { label = "Yes" } } }, function(index)
      test.eq(nil, index)
      calls = calls + 1
    end)
    local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
    if action == "focus" then
      api.nvim_set_current_win(origin)
    elseif action == "window" then
      api.nvim_win_close(win, true)
    elseif action == "escape" then
      press("<Esc>")
    else
      handle.cancel()
    end
    assert(vim.wait(200, function()
      return calls > 0
    end))
    handle.cancel()
    test.eq(1, calls)
    assert(not api.nvim_win_is_valid(win) and not api.nvim_buf_is_valid(buf))
    test.eq(origin, api.nvim_get_current_win())
  end
end)

test.it("selection provides direct choice keys and rejects duplicate keys", function()
  local result
  local options = {
    prompt = "Choose",
    choices = { { label = "First", key = "f" }, { label = "Second", key = "s" } },
  }
  select_window.open(options, function(index)
    result = index
  end)
  press("S")
  test.eq(2, result)
  options.choices[2].key = "F"
  local ok, err = pcall(select_window.open, options, function() end)
  assert(not ok and tostring(err):find("Duplicate choice key: f", 1, true))
end)

test.it("selection and confirmation share theme groups and allow local style overrides", function()
  local selection_group = "BaseToolsSelectSelected"
  api.nvim_set_hl(0, selection_group, { link = "Visual" })
  local function selected_group()
    local namespace = api.nvim_get_namespaces()["base_tools.select"]
    local extmarks = api.nvim_buf_get_extmarks(0, namespace, 0, -1, { details = true })
    return extmarks[1][4].hl_group
  end
  local default = select_window.open({ prompt = "Choose", choices = { { label = "One" } } }, function() end)
  test.eq(selection_group, selected_group())
  test.eq("Visual", api.nvim_get_hl(0, { name = selection_group, link = true }).link)
  test.eq("FloatTitle", api.nvim_get_hl(0, { name = "BaseToolsSelectTitle", link = true }).link)
  assert(vim.wo.winhighlight:find("FloatBorder:BaseToolsSelectBorder", 1, true))
  default.cancel()

  local custom = select_window.confirm({
    prompt = "Continue?",
    style = {
      border = "single",
      winblend = 15,
      winhighlight = "Normal:NormalFloat",
      selected_hl = "Visual",
    },
  }, function() end)
  test.eq("┌", api.nvim_win_get_config(0).border[1])
  test.eq(15, vim.wo.winblend)
  test.eq("Normal:NormalFloat", vim.wo.winhighlight)
  test.eq("Visual", selected_group())
  custom.cancel()
end)

test.it("confirmation uses a safe default and reports a boolean after cleanup", function()
  local origin = api.nvim_get_current_win()
  for _, case in ipairs({ { "<CR>", false }, { "y", true }, { "n", false }, { "<Esc>", false } }) do
    local result, calls = nil, 0
    local handle = select_window.confirm({ prompt = "Continue?" }, function(accepted)
      test.eq(origin, api.nvim_get_current_win())
      result, calls = accepted, calls + 1
    end)
    local text = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    assert(text:match("Yes %(y%)%s+No %(n%)"))
    press(case[1])
    test.eq(case[2], result)
    handle.cancel()
    test.eq(1, calls)
  end

  local result
  select_window.confirm(
    { prompt = "Update the require path?", yes_label = "Modify", no_label = "Cancel" },
    function(accepted)
      result = accepted
    end
  )
  local text = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  assert(text:match("Modify %(y%)%s+Cancel %(n%)"))
  press("<Left>")
  press("<CR>")
  test.eq(true, result)
end)

test.it("confirmation hides and restores the cursor and navigates with h and l", function()
  local original = vim.o.guicursor
  for _, cursor in ipairs({ "", "n:block,i:ver25" }) do
    vim.o.guicursor = cursor
    local result
    select_window.confirm({ prompt = "Continue?" }, function(accepted)
      test.eq(cursor, vim.o.guicursor)
      result = accepted
    end)
    assert(vim.o.guicursor:find("BaseToolsSelectHiddenCursor", 1, true))
    test.eq(100, api.nvim_get_hl(0, { name = "BaseToolsSelectHiddenCursor" }).blend)
    press("h")
    press("l")
    press("<CR>")
    test.eq(false, result)

    select_window.confirm({ prompt = "Continue?" }, function(accepted)
      result = accepted
    end)
    press("h")
    press("<CR>")
    test.eq(true, result)
    test.eq(cursor, vim.o.guicursor)
  end

  local handle = select_window.confirm({ prompt = "Continue?", style = { hide_cursor = false } }, function() end)
  test.eq("n:block,i:ver25", vim.o.guicursor)
  handle.cancel()

  local origin = api.nvim_get_current_win()
  handle = select_window.confirm({ prompt = "Continue?" }, function() end)
  api.nvim_set_current_win(origin)
  test.eq("n:block,i:ver25", vim.o.guicursor)
  handle.cancel()

  local result
  select_window.confirm({ prompt = "Continue?", yes_key = "h" }, function(accepted)
    result = accepted
  end)
  vim.o.guicursor = "n:ver25"
  press("h")
  test.eq(true, result)
  test.eq("n:ver25", vim.o.guicursor)
  vim.o.guicursor = original
end)

test.it("confirmation blocks global normal mappings by default and can opt out", function()
  local global = 0
  vim.keymap.set("n", "<F5>", function()
    global = global + 1
  end)

  local handle = select_window.confirm({ prompt = "Continue?" }, function() end)
  local mappings = {}
  for _, mapping in ipairs(api.nvim_buf_get_keymap(0, "n")) do
    mappings[mapping.lhs] = mapping
  end
  test.eq("", mappings["<F5>"].rhs)
  test.eq(nil, mappings["<F5>"].callback)
  handle.cancel()
  test.eq(0, global)

  press("<F5>")
  test.eq(1, global)

  handle = select_window.open({ prompt = "Choose", choices = { { label = "One" } } }, function() end)
  press("<F5>")
  test.eq(2, global)
  handle.cancel()

  handle = select_window.confirm({ prompt = "Continue?", block_global_keymaps = false }, function() end)
  press("<F5>")
  test.eq(3, global)
  handle.cancel()

  local ok, err = pcall(select_window.confirm, { prompt = "Continue?", block_global_keymaps = "yes" }, function() end)
  assert(not ok and tostring(err):find("Expected a boolean for block_global_keymaps", 1, true))
  vim.keymap.del("n", "<F5>")
end)

test.it("confirmation underlines only enabled shortcut characters across redraws", function()
  local handle = select_window.confirm({
    prompt = "Continue?",
    yes_label = "删除",
    yes_key = "D",
    no_key = false,
  }, function() end)
  local ns = api.nvim_get_namespaces()["base_tools.select.shortcuts"]
  local function check_shortcut()
    local marks = api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })
    test.eq(1, #marks)
    local _, row, col, details = unpack(marks[1])
    local line = api.nvim_buf_get_lines(0, row, row + 1, false)[1]
    assert(line:match("删除 %(D%)%s+No%s*$"))
    test.eq("D", line:sub(col + 1, details.end_col))
    test.eq(true, api.nvim_get_hl(0, { name = details.hl_group }).underline)
  end
  check_shortcut()
  press("h")
  api.nvim_exec_autocmds("VimResized", {})
  check_shortcut()
  handle.cancel()
end)

test.it("confirmation accepts configurable and disabled choice shortcuts", function()
  local handled = 0
  vim.keymap.set("n", "y", function()
    handled = handled + 1
  end)

  local result
  local handle = select_window.confirm({ prompt = "Continue?" }, function(accepted)
    result = accepted
  end)
  press("y")
  test.eq(true, result)
  test.eq(0, handled)
  handle.cancel()
  vim.keymap.del("n", "y")

  local custom
  handle = select_window.confirm({ prompt = "Continue?", yes_key = "d", no_key = "c" }, function(accepted)
    custom = accepted
  end)
  local mapped = {}
  for _, mapping in ipairs(api.nvim_buf_get_keymap(0, "n")) do
    mapped[mapping.lhs] = mapping.callback
  end
  test.eq(nil, mapped["y"])
  test.eq(nil, mapped["n"])
  assert(mapped["d"] ~= nil and mapped["c"] ~= nil)
  press("D")
  test.eq(true, custom)
  handle.cancel()

  local disabled
  handle = select_window.confirm({ prompt = "Continue?", yes_key = false, no_key = false }, function(accepted)
    disabled = accepted
  end)
  mapped = {}
  for _, mapping in ipairs(api.nvim_buf_get_keymap(0, "n")) do
    mapped[mapping.lhs] = mapping.callback
  end
  test.eq(nil, mapped["y"])
  test.eq(nil, mapped["n"])
  press("<Esc>")
  test.eq(false, disabled)
  handle.cancel()

  local ok, err = pcall(select_window.confirm, { prompt = "Continue?", yes_key = "n", no_key = "n" }, function() end)
  assert(not ok and tostring(err):find("Duplicate choice key: n", 1, true))
end)

test.run()

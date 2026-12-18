vim.opt.rtp:prepend(vim.fn.getcwd())
local t = require("base_tools.test")
local input = require("base_tools.input")
local api = vim.api

t.it("input float options are shared and do not open a window", function()
  local style = { row = 3, width = 30, border = "single", winblend = 10 }
  local windows = #api.nvim_list_wins()
  local frame = input.float_options(style, { height = 4, title = "Authentication" })
  t.eq(windows, #api.nvim_list_wins())
  t.eq(3, frame.config.row)
  t.eq(30, frame.config.width)
  t.eq(4, frame.config.height)
  t.eq("single", frame.config.border)
  t.eq(10, frame.win_options.winblend)
  t.eq("Authentication", frame.config.title)
  t.eq(nil, style.title)
end)

t.it("input float footer follows the border independently of the title", function()
  local footer = { { "Esc cancel", "Comment" } }
  local options = { footer = footer, footer_pos = "right" }
  local frame = input.float_options({ border = "single" }, options)
  t.eq(nil, frame.config.title)
  t.eq(footer, frame.config.footer)
  t.eq("right", frame.config.footer_pos)
  for _, border in ipairs({ "none", "" }) do
    frame = input.float_options({ border = border }, options)
    t.eq(nil, frame.config.footer)
    t.eq(nil, frame.config.footer_pos)
  end
end)

t.it("input float options pass through shared border labels", function()
  local labels = { top = { center = "Authentication" }, bottom = { right = "Esc cancel" } }
  local options = input.float_options({ border = "single", width = 30 }, { border_labels = labels })
  t.eq(labels, options.border_labels)
  local view = require("base_tools.float").open(options)
  local config = api.nvim_win_get_config(view.win)
  t.eq("Authentication", config.title[2][1])
  t.eq("Esc cancel", config.footer[#config.footer][1])
  view:close()
end)

t.it("editable input feedback keeps other border labels and restores the original left label", function()
  local handle = input.open({
    default = "draft",
    prompt = "Value: ",
    style = { width = 40 },
    border_labels = { bottom = { left = "Ready", right = "Esc cancel" } },
    validate = function(text)
      return text == "valid" or "Invalid value"
    end,
  }, function() end)
  local function has_labels(left)
    local layout = handle:get_layout()
    local config = layout and api.nvim_win_get_config(layout.frame_win)
    local footer = config and config.footer
    return footer and footer[1][1] == left and footer[#footer][1] == "Esc cancel"
  end
  assert(vim.wait(1000, function()
    return has_labels("Invalid value")
  end))
  local buf = handle:get_layout().buf
  api.nvim_buf_set_lines(buf, 0, -1, false, { "valid" })
  api.nvim_exec_autocmds("TextChanged", { buffer = buf })
  assert(vim.wait(1000, function()
    return has_labels("Ready")
  end))
  handle:cancel()
  assert(vim.wait(1000, function()
    return not api.nvim_buf_is_valid(buf)
  end))
end)

t.it("input handle returns layout and cancels once after cleanup", function()
  local original = api.nvim_get_current_win()
  local calls = 0
  local opened
  local handle = input.open({ default = "draft" }, function(value)
    t.eq(nil, value)
    t.eq(original, api.nvim_get_current_win())
    t.eq(false, api.nvim_win_is_valid(opened.win))
    calls = calls + 1
  end)
  assert(vim.wait(1000, function()
    opened = handle:get_layout()
    return opened ~= nil
  end))
  t.eq({ "draft" }, api.nvim_buf_get_lines(opened.buf, 0, -1, false))
  handle:cancel()
  handle:cancel()
  assert(vim.wait(1000, function()
    return calls == 1
  end))
  t.eq(nil, handle:get_layout())
end)

t.it("input reserves prompt space and cleans up both windows on native close", function()
  local prompt = "编辑路径: "
  local path = "/some/long/directory/file.lua"
  for _, width in ipairs({ 40, 14 }) do
    local calls = 0
    local handle = input.open({ default = path, prompt = prompt, style = { width = width } }, function(value)
      t.eq(nil, value)
      calls = calls + 1
    end)
    assert(vim.wait(1000, function()
      return handle:get_layout() ~= nil
    end))

    local box = handle:get_layout()
    local editor, frame = api.nvim_win_get_config(box.win), api.nvim_win_get_config(box.frame_win)
    local prompt_buf = api.nvim_win_get_buf(box.frame_win)
    t.eq(false, frame.focusable)
    t.eq(box.frame_win, editor.win)
    t.eq({ prompt }, api.nvim_buf_get_lines(prompt_buf, 0, -1, false))
    t.eq({ path }, api.nvim_buf_get_lines(box.buf, 0, -1, false))
    t.eq(width == 40 and vim.fn.strdisplaywidth(prompt) or 0, editor.col)
    t.eq(width == 40 and 0 or 1, editor.row)
    t.eq(box.width - editor.col, editor.width)

    api.nvim_win_close(box.frame_win, true)
    assert(vim.wait(1000, function()
      return calls == 1
    end))
    handle.cancel()
    t.eq(1, calls)
    t.eq(false, api.nvim_win_is_valid(box.win))
    t.eq(false, api.nvim_buf_is_valid(box.buf))
    t.eq(false, api.nvim_buf_is_valid(prompt_buf))
  end
end)

t.it("input fills the space on its right after a long-line cursor jump", function()
  local path = "/目录/with-a-long-name/another/deep/directory/main.lua"
  local handle = input.open({ default = path, prompt = "Path: ", style = { width = 30 } }, function() end)
  assert(vim.wait(1000, function()
    return handle:get_layout() ~= nil
  end))
  local box = handle:get_layout()
  local width = api.nvim_win_get_width(box.win)
  local cursor = api.nvim_win_get_cursor(box.win)
  local last_column = vim.fn.strdisplaywidth(path) + (cursor[2] == #path and 1 or 0)

  api.nvim_win_call(box.win, function()
    vim.fn.winrestview({ leftcol = last_column - 8 })
  end)
  api.nvim_exec_autocmds("WinScrolled", { pattern = tostring(box.win) })
  assert(vim.wait(1000, function()
    return api.nvim_win_call(box.win, vim.fn.winsaveview).leftcol == last_column - width
  end))
  t.eq(cursor, api.nvim_win_get_cursor(box.win))
  t.eq({ path }, api.nvim_buf_get_lines(box.buf, 0, -1, false))
  handle.cancel()
  assert(vim.wait(1000, function()
    return not api.nvim_win_is_valid(box.win)
  end))
end)

t.it("input keeps the suffix in view when selecting and replacing a fragment", function()
  local prefix, stem, suffix = "/目录/" .. ("nested/"):rep(8), "privileged", ".lua"
  local path = prefix .. stem .. suffix
  local controller = input.new({ escape_to_normal = true })
  local handle = controller.open({
    prompt = "Move to: ",
    style = { width = 80 },
    default = { prefix, { text = stem, selected = true }, suffix },
  }, function() end)
  assert(vim.wait(1000, function()
    return handle.get_layout() ~= nil
  end))
  local win = handle.get_layout().win
  local width = api.nvim_win_get_width(win)
  local view = api.nvim_win_call(win, vim.fn.winsaveview)
  t.eq("s", api.nvim_get_mode().mode)
  t.eq({ 1, #prefix }, api.nvim_win_get_cursor(win))
  t.eq(vim.fn.strdisplaywidth(path) - width, view.leftcol)
  t.eq({ path }, api.nvim_buf_get_lines(api.nvim_win_get_buf(win), 0, -1, false))
  local new_stem = "privileged_v2"
  local renamed = prefix .. new_stem .. suffix
  api.nvim_feedkeys(new_stem .. vim.keycode("<Esc>"), "xt", false)
  t.eq("n", api.nvim_get_mode().mode)
  t.eq({ renamed }, api.nvim_buf_get_lines(api.nvim_win_get_buf(win), 0, -1, false))
  assert(
    vim.wait(1000, function()
      local current = api.nvim_win_call(win, vim.fn.winsaveview)
      return current.leftcol + width == vim.fn.strdisplaywidth(renamed)
    end),
    "the suffix was clipped after typing"
  )
  t.eq({ 1, #prefix + #new_stem - 1 }, api.nvim_win_get_cursor(win))
  handle.cancel()
  assert(vim.wait(1000, function()
    return not api.nvim_win_is_valid(win)
  end))
end)

t.it("input file completion resolves relative values against an explicit directory", function()
  local origin_cwd = vim.fn.getcwd()
  local directory = vim.fn.tempname() .. " [input] directory"
  assert(vim.fn.mkdir(directory .. "/nested dir", "p") == 1)
  assert(vim.fn.writefile({}, directory .. "/nested dir/test.txt") == 0)
  local root = assert(vim.uv.fs_realpath(directory))
  local handle = input.open({ completion_cwd = root, completion = "file" }, function() end)
  assert(vim.wait(1000, function()
    return handle:get_layout() ~= nil
  end))

  local box = handle:get_layout()
  local complete = require("base_tools.input.buffer").complete
  for _, case in ipairs({
    { "nested dir/tes", "nested dir/test.txt" },
    { vim.fn.fnameescape(root) .. "/nested dir/tes", root .. "/nested dir/test.txt" },
  }) do
    local lead, match = unpack(case)
    api.nvim_buf_set_lines(box.buf, 0, -1, false, { lead })
    api.nvim_win_set_cursor(box.win, { 1, #lead })
    t.eq(0, complete(1, ""))
    t.eq({ { word = match, equal = 1 } }, complete(0, lead))
  end
  t.eq(origin_cwd, vim.fn.getcwd())
  handle:cancel()
  assert(vim.wait(1000, function()
    return not api.nvim_win_is_valid(box.win)
  end))
  assert(vim.fn.delete(directory, "rf") == 0)
end)

t.run()

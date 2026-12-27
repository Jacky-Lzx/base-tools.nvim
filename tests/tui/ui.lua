local test = require("base_tools.test")
test.it("reads composed RGB cells after Unicode, scrolling and resize", function(t)
  local ui = t:ui({ width = 80, height = 20 })
  ui:lua(function()
    vim.api.nvim_set_hl(0, "Probe", { fg = 0x12ab34, bg = 0x345678 })
    vim.api.nvim_buf_set_lines(
      0,
      0,
      -1,
      false,
      { "first", "中 test test", unpack(vim.tbl_map(tostring, vim.fn.range(1, 40))) }
    )
    vim.api.nvim_buf_set_extmark(0, vim.api.nvim_create_namespace("probe"), 1, 4, { end_col = 13, hl_group = "Probe" })
    vim.cmd.redraw()
  end)
  ui:wait_text("中 test test")
  ui:assert_text_color("test", { foreground = 0x12ab34, background = 0x345678 })
  assert(not pcall(ui.assert_text_color, ui, "test", { foreground = 1 }))
  ui:input("<C-e>")
  ui:wait(function()
    return ui:cell(1, 4).text == "t"
  end)
  test.eq(0x12ab34, ui:cell(1, 4).foreground)
  ui:resize(50, 16)
  ui:wait(function()
    return ui.width == 50 and ui.height == 16
  end)
  ui:wait_text("中 test")
end)
test.it("receives child notifications and reports RPC errors", function(t)
  local ui = t:ui()
  ui:lua("vim.rpcnotify(1,'ready',...)", 42)
  test.eq({ 42 }, ui:wait_notification("ready"))
  assert(not pcall(ui.lua, ui, "error('probe')"))
  ui:input("ihello<Esc>")
  ui:wait_text("hello")
end)
test.run()

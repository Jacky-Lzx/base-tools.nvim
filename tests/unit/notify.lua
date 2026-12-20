local test = require("base_tools.test")
local context = require("base_tools.context")

test.it("compact notifications fit the echo and preserve full provider details", function(t)
  local notify = t:stub(vim, "notify")
  local ctx = context.new("夜.nvim", { notify = { compact = true, max_width = 25 } }):with_keymap_prefix("View")
  local long = "Cannot load " .. string.rep("夜", 40)
  local multiline = "Download\tfailed\r\nremote: unavailable"
  ctx:info(long)
  ctx:warn(multiline)
  ctx:error(string.rep("x", 80) .. ":12: bad path")
  ctx:info(long, { fallback = "Saved", markdown = true })
  ctx:warn("夜.nvim: Short")
  ctx:warn("夜.nvim [op]: failed")
  ctx:warn(multiline, { compact = false, body = "override" })
  for i = 1, 6 do
    local text, _, opts = unpack(notify.calls[i])
    assert(vim.fn.strdisplaywidth(text) <= 25 and not text:find("[\r\n\t]"))
    assert(opts.compact == nil and opts.max_width == nil and opts.fallback == nil)
  end
  local levels = vim.log.levels
  test.eq(levels.INFO, notify.calls[1][2])
  assert(vim.endswith(notify.calls[1][1], "…"))
  test.eq(long, notify.calls[1][3].body)
  test.eq("夜.nvim: Download failed…", notify.calls[2][1])
  test.eq(multiline, notify.calls[2][3].body)
  test.eq(levels.WARN, notify.calls[2][2])
  test.eq(levels.ERROR, notify.calls[3][2])
  assert(vim.endswith(notify.calls[3][1], "bad path"))
  test.eq("夜.nvim: Saved", notify.calls[4][1])
  assert(notify.calls[4][3].markdown)
  test.eq("夜.nvim: Short", notify.calls[5][1])
  test.eq("夜.nvim [op]: failed", notify.calls[6][1])
  test.eq("夜.nvim: " .. multiline, notify.calls[7][1])
  test.eq("override", notify.calls[7][3].body)
end)

test.it("result notifications ignore success and cancellation", function(t)
  local notify = t:stub(vim, "notify")
  local ctx = context.new("example", { notify = { compact = true } })
  ctx:notify_result(true, "ignored")
  ctx:notify_result(nil, nil)
  ctx:notify_result(nil, string.rep("a", vim.o.columns))
  ctx:notify_result(false, "warn", vim.log.levels.WARN)
  test.eq(2, notify:count())
  test.eq(vim.o.columns - 1, vim.fn.strdisplaywidth(notify.calls[1][1]))
  test.eq(vim.log.levels.ERROR, notify.calls[1][2])
  test.eq(vim.log.levels.WARN, notify.calls[2][2])
  ctx:warn("test", { max_width = 4 })
  test.eq("exa…", notify.calls[3][1])
end)

test.it("derived contexts keep the owner and inspect Lua values without mutating options", function(t)
  local notify = t:stub(vim, "notify")
  local root = context.new("demo", { notify = { markdown = false } }):with_keymap_prefix("List")
  local defaults = { title = "Status" }
  local child = root:with_notify(defaults)
  defaults.title = "changed"
  local opts = { summary = "Two jobs" }
  local value = { 1, 2 }
  child:inspect(value, opts)
  root:inspect(value)
  child:warn("problem", { title = "Warning" })
  test.eq("[List] Open", context.keymap_desc(child, "Open"))
  test.eq({ summary = "Two jobs" }, opts)
  test.eq("demo: Two jobs", notify.calls[1][1])
  test.eq(vim.log.levels.INFO, notify.calls[1][2])
  test.eq({
    source = "demo",
    title = "Status",
    markdown = false,
    filetype = "lua",
    body = vim.inspect(value),
  }, notify.calls[1][3])
  test.eq("demo: " .. vim.inspect(value), notify.calls[2][1])
  test.eq("demo", notify.calls[2][3].title)
  test.eq("Warning", notify.calls[3][3].title)
end)

test.run()

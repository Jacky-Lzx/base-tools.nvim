vim.opt.rtp:prepend(vim.fn.getcwd())
local test = require("base_tools.test")
local render = require("base_tools.table").render
local eq = test.eq

test.it("base-tools.table fits columns by priority", function()
  local opts = {
    width = 40,
    gap = 1,
    columns = {
      { key = "name", header = "Name", priority = 100 },
      { key = "state", header = "State", priority = 80 },
      { key = "root", header = "Root", min_width = 6, priority = 20, truncate = "start" },
    },
    rows = { { name = "alpha", state = "ready", root = "/workspace/nvim" } },
  }
  local function at(width)
    return render(vim.tbl_extend("force", {}, opts, { width = width }))
  end
  local original = vim.deepcopy(opts)
  eq({ "Name  State Root", "alpha ready /workspace/nvim" }, render(opts))
  eq({ "Name  State Root", "alpha ready …/nvim" }, at(18))
  eq({ "Name State Root", "alp… ready …/nvim" }, at(17))
  eq({ "Name  State", "alpha ready" }, at(13))
  eq({ "Name", "alp…" }, at(4))
  eq({ "…", "…" }, at(1))
  eq({}, at(0))
  eq(original, opts)

  eq(
    { "One", "111" },
    render({
      width = 3,
      columns = { { key = 1, header = "One" }, { key = 2, header = "Two" } },
      rows = { { 111, 222 } },
    })
  )
end)

test.it("base-tools.table measures Unicode and formats scalar cells", function()
  local columns = { { key = "text" }, { key = "number" }, { key = "flag" }, { key = "empty" } }
  local rows = { { text = "中👩‍💻", number = 12, flag = false }, { text = "a\tb\nc", flag = true } }
  eq({ "中👩‍💻   12  false", "a b c      true" }, render({ width = 40, columns = columns, rows = rows }))
  local grapheme = "👩‍💻"
  for _, ambiwidth in ipairs({ "single", "double" }) do
    vim.o.ambiwidth = ambiwidth
    local glyph_width = vim.fn.strdisplaywidth(grapheme)
    local marker_width = vim.fn.strdisplaywidth("…")
    local lines = render({
      width = glyph_width + marker_width,
      columns = { { key = 1 } },
      rows = { { grapheme .. "long" } },
    })
    eq({ grapheme .. "…" }, lines)
    for width = 0, 24 do
      for _, line in ipairs(render({ width = width, columns = columns, rows = rows })) do
        assert(vim.fn.strdisplaywidth(line) <= width)
      end
    end
  end
  vim.o.ambiwidth = "single"
end)

test.it("base-tools.table handles empty and invalid inputs", function()
  eq({}, render({ width = 20, columns = {}, rows = { {} } }))
  eq({ "Label" }, render({ width = 20, columns = { { key = 1, header = "Label" } }, rows = {} }))
  eq({}, render({ width = 20, columns = { { key = 1 } }, rows = {} }))
  for _, opts in ipairs({
    { width = -1, columns = {}, rows = {} },
    { width = 10, gap = -1, columns = {}, rows = {} },
    { width = 10, columns = { { header = "Missing key" } }, rows = {} },
    { width = 10, columns = { { key = 1, min_width = 0 } }, rows = {} },
    { width = 10, columns = { { key = 1, priority = math.huge } }, rows = {} },
    { width = 10, columns = { { key = 1, truncate = "other" } }, rows = {} },
    { width = 10, columns = { { key = 1 } }, rows = { { {} } } },
  }) do
    assert(not pcall(render, opts), vim.inspect(opts))
  end
end)

test.it("styled tables preserve byte positions for identical labels and multibyte separators", function()
  local render_chunks = require("base_tools.table").render_chunks
  local opts = {
    width = 40,
    separator = { " │ ", "Comment" },
    columns = { { key = "name", header = { "Client", "Title" } }, { key = "state", header = "Status" } },
    rows = { { name = "中Attached", state = { "Attached", "DiagnosticOk" } } },
  }
  local original = vim.deepcopy(opts)
  local lines, spans = render_chunks(opts)
  eq({ "Client     │ Status", "中Attached │ Attached" }, lines)
  eq({ 0, 6, "Title" }, spans[1][1])
  eq({ { 11, 16, "Comment" }, { 16, 24, "DiagnosticOk" } }, spans[2])
  eq(original, opts)
  local buf = vim.api.nvim_create_buf(false, true)
  local ns = vim.api.nvim_create_namespace("base-table-test")
  require("base_tools.renderer").new({ buf = buf, namespace = ns }):render(lines, spans)
  local marks = vim.api.nvim_buf_get_extmarks(buf, ns, { 1, 0 }, -1, { details = true })
  eq(16, marks[2][3])
  eq("DiagnosticOk", marks[2][4].hl_group)
  vim.api.nvim_buf_delete(buf, { force = true })
end)

test.it("styled tables honor clipping, hidden columns, whitespace and width budgets", function()
  local render_chunks = require("base_tools.table").render_chunks
  local opts = {
    width = 4,
    columns = { { key = 1, truncate = "start", priority = 10 }, { key = 2 } },
    rows = { { { "abcdef", "Title" }, { "x", "Comment" } }, { { "  ", "Title" } } },
    separator = { " │ ", "Normal" },
  }
  local lines, spans = render_chunks(opts)
  eq({ "…def", "" }, lines)
  eq({ { { 0, #"…def", "Title" } }, {} }, spans)
  for width = 0, 16 do
    opts.width = width
    lines, spans = render_chunks(opts)
    eq(#lines, #spans)
    for i, line in ipairs(lines) do
      assert(vim.fn.strdisplaywidth(line) <= width)
      for _, span in ipairs(spans[i]) do
        assert(span[1] < span[2] and span[2] <= #line)
      end
    end
  end
  eq(1, select("#", render({ width = 10, columns = {}, rows = {} })))
end)

test.run()

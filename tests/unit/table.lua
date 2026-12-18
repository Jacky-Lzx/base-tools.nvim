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

test.run()

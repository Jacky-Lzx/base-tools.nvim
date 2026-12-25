local test = require("base_tools.test")
local styled = require("base_tools.text")
local markdown = require("base_tools.markdown.inline")

test.it("inline formatting, escaping, malformed input and Unicode layout", function()
  local function render(text)
    return styled.chunks_text(markdown.parse(text))
  end
  local function styled_text(text, style, group)
    local pieces = {}
    for _, chunk in ipairs(markdown.parse(text)) do
      if (not style or chunk[3] == style) and (not group or chunk[2] == group) then
        pieces[#pieces + 1] = chunk[1]
      end
    end
    return table.concat(pieces)
  end
  for _, case in ipairs({
    { "Enabled **Inlay Hints**", "Enabled Inlay Hints" },
    { "__bold__ and _italic_", "bold and italic" },
    { "**bold *italic***", "bold italic" },
    { "*italic **bold***", "italic bold" },
    { "***both***", "both" },
    { "~~old~~ **new**", "old new" },
    { "`**literal**`", "**literal**" },
    { "`` `tick` ``", "`tick`" },
    { "**`a_b`**", "a_b" },
    { "foo_bar_baz", "foo_bar_baz" },
    { "_中文_。", "中文。" },
    { "\\*literal\\*", "*literal*" },
    { "`\\*literal*`", "\\*literal*" },
    { "[**guide**](https://example.com/a_(b))", "guide" },
    { "[broken](url", "[broken](url" },
    { "**open", "**open" },
    { "unclosed `code", "unclosed `code" },
    { "**中文**\n\n`a_b`", "中文\n\na_b" },
    { "```lua\nlocal x = '**literal**'\n```", "```lua\nlocal x = '**literal**'\n```" },
  }) do
    test.eq(case[2], render(case[1]))
  end
  test.eq("Inlay Hints", styled_text("Enabled **Inlay Hints**", "Bold"))
  test.eq("italic", styled_text("**bold *italic***", "BoldItalic"))
  test.eq("both", styled_text("***both***", "BoldItalic"))
  test.eq("old", styled_text("~~old~~", "Strike"))
  test.eq("**literal**", styled_text("`**literal**`", nil, "@markup.raw"))
  test.eq("guide", styled_text("[**guide**](url)", "Bold", "@markup.link.label"))

  local multiline = styled.wrap_chunks(markdown.parse("**one**\n\n_two_"), 10)
  test.eq(3, #multiline)
  test.eq("one", styled.chunks_text(multiline[1]))
  test.eq("", styled.chunks_text(multiline[2]))
  test.eq("two", styled.chunks_text(multiline[3]))
  local sample = "普通 **中文 é🦀加粗** _斜体_ `a_b` ~~删除~~ [文档](https://example.com)"
  for _, ambiwidth in ipairs({ "single", "double" }) do
    vim.o.ambiwidth = ambiwidth
    for width = 1, 24 do
      local chunks = markdown.parse(sample)
      for _, line in ipairs(styled.wrap_chunks(chunks, width)) do
        assert(vim.fn.strdisplaywidth(styled.chunks_text(line)) <= width)
      end
      assert(vim.fn.strdisplaywidth(styled.chunks_text(styled.clip_chunks(chunks, width))) <= width)
    end
  end
  vim.o.ambiwidth = "single"
  local oversized = string.rep("[", 2000) .. " unmatched"
  test.eq(oversized, render(oversized))
end)

test.it("source spans reproduce visible chunks", function()
  -- The concealed source must produce exactly the same visible text as a popup,
  -- including nested styles, partial delimiters, escapes and code span padding.
  for _, text in ipairs({
    "Enabled **Inlay Hints**",
    "__bold__ and _italic_",
    "***both***",
    "**bold *italic***",
    "*italic **bold***",
    "**partial***",
    "***partial**",
    "中文 **粗体** 和 ~~删除~~",
    "Read [**文档**](https://example.com/a_(b))",
    "\\*literal\\* and `**code**`",
    "`` `tick` ``",
    "**` padded `**",
    "one\n\n_two_",
    "```lua\n'**literal**'\n```",
    "**open [unclosed](url",
  }) do
    for _, enabled in ipairs({ true, false }) do
      local source = vim.split(text, "\n", { plain = true })
      local hidden = {}
      local chunks, spans = markdown.parse(text, { enabled = enabled, source = true })
      for _, mark in ipairs(spans) do
        assert(mark.col >= 0 and mark.finish <= #source[mark.row + 1])
        if mark.conceal then
          hidden[mark.row] = hidden[mark.row] or {}
          for col = mark.col, mark.finish - 1 do
            assert(not hidden[mark.row][col], "conceal ranges must not overlap")
            hidden[mark.row][col] = true
          end
        end
      end
      local visible = {}
      for row, line in ipairs(source) do
        local bytes = {}
        for col = 1, #line do
          if not (hidden[row - 1] and hidden[row - 1][col - 1]) then
            bytes[#bytes + 1] = line:sub(col, col)
          end
        end
        visible[row] = table.concat(bytes)
      end
      test.eq(styled.chunks_text(chunks), table.concat(visible, "\n"))
    end
  end
end)

test.it("custom groups apply to nested styles and source markers", function()
  local chunks, spans = markdown.parse("a[**中**](url)`x`", {
    source = true,
    base = "Base",
    groups = { link = "Label", code = "Raw", conceal = "Hidden" },
  })
  test.eq({ { "a", "Base" }, { "中", "Label", "Bold" }, { "x", "Raw" } }, chunks)
  local seen = {}
  for _, mark in ipairs(spans) do
    if mark.conceal then
      test.eq("Hidden", mark.hl)
    end
    seen[mark.hl] = true
  end
  test.eq({ Base = true, Label = true, Raw = true, Hidden = true }, seen)
  local plain, marks = markdown.parse("**literal**", { enabled = false })
  test.eq({ { "**literal**", "Normal" } }, plain)
  assert(marks == nil)
end)

test.run()

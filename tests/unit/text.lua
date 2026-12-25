vim.opt.rtp:prepend(vim.fn.getcwd())
local test = require("base_tools.test")

test.it("base-tools.text", function()
  local text = require("base_tools.text")

  local eq = test.eq

  eq({ "短", 0, #"短", 0 }, { text.clip("短", 2) })
  eq({ "中文…", 0, #"中文", 0 }, { text.clip("中文路径", 5) })
  eq({ "…src.lua", 5, 12, #"…" }, { text.clip("some/src.lua", 8, { side = "start" }) })
  eq({ "lua", 4, 7, 0 }, { text.clip("vim.lua", 3, { side = "start", ellipsis = false }) })
  eq({ "", 0, 0, 0 }, { text.clip("text", 0) })

  for _, grapheme in ipairs({ "é", "👩‍💻", "🇨🇳", "✊🏽", "1️⃣" }) do
    local cells = vim.fn.strdisplaywidth(grapheme) + 1
    eq({ grapheme .. "…", 0, #grapheme, 0 }, { text.clip(grapheme .. "xxx", cells) })
    eq({ "…" .. grapheme, 3, 3 + #grapheme, #"…" }, { text.clip("xxx" .. grapheme, cells, { side = "start" }) })
  end
  vim.o.ambiwidth = "double"
  eq({ ".", 0, 0, 0 }, { text.clip("abcd", 1) })
  vim.o.ambiwidth = "single"
end)

test.it("clipping preserves display boundaries and byte ranges across budgets", function()
  local clip = require("base_tools.text").clip
  for _, value in ipairs({ "abcdef", "a\tbcd", "a\t́bcd", "中文a👩‍💻é🇨🇳z", "✊🏽abc1️⃣" }) do
    local chars = vim.fn.split(value, [[\zs]])
    for _, side in ipairs({ "start", "end" }) do
      for _, marker in ipairs({ "", "…", ">>" }) do
        for cells = math.max(1, vim.fn.strdisplaywidth(marker)), vim.fn.strdisplaywidth(value) - 1 do
          local kept = ""
          for i = 1, #chars do
            local next_text = side == "start" and chars[#chars - i + 1] .. kept or kept .. chars[i]
            if vim.fn.strdisplaywidth(side == "start" and marker .. next_text or next_text .. marker) > cells then
              break
            end
            kept = next_text
          end
          local expected = side == "start" and { marker .. kept, #value - #kept, #value, #marker }
            or { kept .. marker, 0, #kept, 0 }
          test.eq(expected, { clip(value, cells, { side = side, ellipsis = marker }) })
        end
      end
    end
  end
end)

test.it("display text and styled wrapping", function()
  local t = require("base_tools.text")
  local eq = test.eq
  eq({ "a\t\n" }, { t.clean("a\0\t\r\n\127") })
  eq("a% b", t.clean("a\t\nb", { tab = "%", newline = " " }))
  local key = t.width_key()
  local ts = vim.bo.tabstop
  vim.bo.tabstop = ts + 1
  assert(key ~= t.width_key())
  vim.bo.tabstop = ts
  eq(4, t.max_width("a\n中文"))
  eq(3, t.max_width({ { "中" }, { "文" } }, 3))
  eq(ts, t.max_width({ { "a" }, { "\t\nb" } }))
  eq(0, t.max_width("abc", 0))
  eq({ "ab", "中", "", "" }, t.wrap("ab中\n\n", 2))
  eq({ "?", "a" }, t.wrap("中ab", 1, { limit = 2 }))
  eq({}, t.wrap("x", 0))
  local style = {}
  local chunks = { { "a", "A", style }, { "bc", "A", style }, { "d", "B" } }
  local lines = t.wrap_chunks(chunks, 2)
  eq({ { { "ab", "A", style } }, { { "c", "A", style }, { "d", "B" } } }, lines)
  assert(lines[2][1][3] == style and chunks[1][1] == "a")
  for _, suffix in ipairs({ "é", "👨‍👩‍👧‍👦", "🇬🇧🇫🇷", "👍🏽", "e" .. string.rep(
    "́",
    1200
  ) }) do
    local value = string.rep("a", 1023) .. suffix .. "\nend"
    local chars = {}
    for char in t.chars(value) do
      chars[#chars + 1] = char
    end
    eq(vim.fn.split(value, [[\zs]]), chars)
  end
end)

test.it("styled clipping preserves metadata and leaves input intact", function()
  local text = require("base_tools.text")
  local style = {}
  local chunks = { { "中", "A", style }, { "abc", "B" } }
  local clipped = text.clip_chunks(chunks, 4, { ellipsis_hl = "Meta" })
  test.eq({ { "中", "A", style }, { "a", "B" }, { "…", "Meta" } }, clipped)
  assert(clipped[1][3] == style)
  test.eq("中abc", text.chunks_text(chunks))
  test.eq(chunks, text.clip_chunks(chunks, 5))
  test.eq({}, text.clip_chunks(chunks, 0))
  test.eq({}, text.clip_chunks({}, 4))
  test.eq({ { "a…" } }, text.clip_chunks({ { "a\nb" } }, 4))
  vim.o.ambiwidth = "double"
  test.eq({ { "." } }, text.clip_chunks(chunks, 1))
  vim.o.ambiwidth = "single"
end)

test.it("flatten chunks measures padding in cells and spans in bytes", function()
  local flatten = require("base_tools.text").flatten_chunks
  local line, spans = flatten(
    { { "中", "Title", "Bold" }, { "", "Empty" }, { " " }, { "é", "Body" } },
    { padding = 1, width = 7 }
  )
  test.eq(" 中 é  ", line)
  test.eq({ { 1, 4, "Title", "Bold" }, { 5, 8, "Body" } }, spans)
  test.eq({ "", {} }, { flatten({}) })
  test.eq("abc", (flatten({ { "abc" } }, { width = 1 })))
end)

test.run()

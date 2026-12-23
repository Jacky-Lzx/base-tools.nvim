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

test.run()

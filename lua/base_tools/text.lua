require("base_tools")
local Context = require("base_tools.context")
local M = {}

--- Clip single-line display text to a cell budget.
---
--- These examples assume the ellipsis occupies one display cell.
---
--- ```lua
--- local clip = require("base_tools.text").clip
--- clip("abcdef", 4)                     -- "abc…", 0, 3, 0
--- clip("abcdef", 4, { side = "start" }) -- "…def", 3, 6, 3
---
--- ```
--- In the second result, `def` is `[3, 6)` in the source and starts at byte
--- offset 3 in the output because `…` occupies three UTF-8 bytes.
---
---@param text string
---@param cells integer
---@param opts? { side?: "start"|"end", ellipsis?: string|false, context?: base_tools.Context }
---@return string clipped
---@return integer first First retained source byte, zero-based.
---@return integer last End of the retained source range, exclusive.
---@return integer offset First retained byte in the clipped output, zero-based.
function M.clip(text, cells, opts)
  local context = opts and opts.context
  if context then
    Context.check(context, "text.clip", type(text) == "string", "Expected text to be a string")
    Context.check(context, "text.clip", type(cells) == "number", "Expected a numeric cell budget")
  end
  if cells <= 0 then
    return "", 0, 0, 0
  end

  local width = vim.fn.strdisplaywidth
  local full_width = width(text)
  if full_width <= cells then
    return text, 0, #text, 0
  end

  opts = opts or {}
  local marker = opts.ellipsis == false and "" or opts.ellipsis or "…"
  if context then
    Context.check(context, "text.clip", type(marker) == "string", "Expected an ellipsis string or false")
  end
  if width(marker) > cells then
    marker = width(".") <= cells and "." or ""
  end

  local from_start = opts.side == "start"
  -- Printable ASCII has one byte per cell. Avoid scanning every prefix of
  -- long logs and paths. A custom marker can contain tabs or combining marks.
  if full_width == #text and (marker == "…" or marker == "" or marker == ".") and not text:find("[^ -~]") then
    local count = math.floor(cells - width(marker))
    if from_start then
      return marker .. text:sub(#text - count + 1), #text - count, #text, #marker
    end
    return text:sub(1, count) .. marker, 0, count, 0
  end

  -- strchars(skipcc) and byteidx use the same display-character boundaries.
  -- Measure the complete candidate so tabs respect the marker's starting column.
  local total = vim.fn.strchars(text, 1)
  -- Regex splitting keeps a combining mark with a preceding control character,
  -- whereas byteidx treats them separately. Preserve the original byte ranges.
  local offsets
  if text:find("%c[\128-\255]") then
    offsets = { [0] = 0 }
    for i, char in ipairs(vim.fn.split(text, [[\zs]])) do
      offsets[i] = offsets[i - 1] + #char
    end
    total = #offsets
  end
  local low, high = 0, total
  local boundary = from_start and #text or 0
  while low < high do
    local count = math.ceil((low + high) / 2)
    local index = from_start and total - count or count
    local pos = offsets and offsets[index] or vim.fn.byteidx(text, index)
    local candidate = from_start and marker .. text:sub(pos + 1) or text:sub(1, pos) .. marker
    if width(candidate) <= cells then
      low, boundary = count, pos
    else
      high = count - 1
    end
  end
  if from_start then
    return marker .. text:sub(boundary + 1), boundary, #text, #marker
  end
  return text:sub(1, boundary) .. marker, 0, boundary, 0
end

return M

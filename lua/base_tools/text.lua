require("base_tools")
local Context = require("base_tools.context")
local M = {}

--- Remove ASCII control characters except tabs and newlines.
--- Replacements are literal, including percent signs.
---@param value any
---@param opts? {tab?:string, newline?:string}
---@return string
function M.clean(value, opts)
  local clean = tostring(value or ""):gsub("[%z\1-\8\11-\31\127]", "")
  if opts then
    clean = clean:gsub("[\t\n]", { ["\t"] = opts.tab, ["\n"] = opts.newline })
  end
  return clean
end

-- Let Neovim segment graphemes, but never split a whole log for a small preview.
-- Withhold the last grapheme of each batch: it may join the next codepoint.
---@param text string
---@return fun():string?
function M.chars(text)
  local position, batch, index = 1, {}, 1
  return function()
    if index > #batch then
      if position > #text then
        return nil
      end
      local size = 1024
      while true do
        local finish = math.min(#text, position + size - 1)
        while finish < #text and text:byte(finish + 1) >= 128 and text:byte(finish + 1) < 192 do
          finish = finish + 1
        end
        batch = vim.fn.split(text:sub(position, finish), "\\zs")
        if finish < #text then
          local tail = table.remove(batch)
          finish = finish - #tail
        end
        if #batch > 0 or finish == #text then
          position, index = finish + 1, 1
          break
        end
        size = size * 2
      end
    end
    local char = batch[index]
    index = index + 1
    return char
  end
end

--- Cache key for display widths in the current buffer.
---@return string
function M.width_key()
  return table.concat(
    {
      vim.o.ambiwidth,
      tostring(vim.o.emoji),
      vim.bo.tabstop,
      vim.bo.vartabstop,
      vim.o.display,
      vim.inspect(vim.fn.getcellwidths()),
    },
    ":"
  )
end

---@alias base_tools.TextChunk {[1]:string, [2]?:any, [3]?:any}

--- Concatenate visible text without highlights or styles.
---@param chunks base_tools.TextChunk[]
---@return string
function M.chunks_text(chunks)
  local parts = {}
  for i, chunk in ipairs(chunks) do
    parts[i] = chunk[1]
  end
  return table.concat(parts)
end

--- Flatten a single line into text and zero-based, end-exclusive byte spans.
--- Preserve the highlight and optional metadata without interpreting them.
---@param chunks base_tools.TextChunk[]
---@param opts? {padding?:integer,width?:integer}
---@return string line
---@return table[] spans
function M.flatten_chunks(chunks, opts)
  local prefix = string.rep(" ", opts and opts.padding or 0)
  local parts, spans, col = { prefix }, {}, #prefix
  for _, chunk in ipairs(chunks) do
    local value = chunk[1]
    if value ~= "" then
      parts[#parts + 1] = value
      if chunk[2] or chunk[3] then
        spans[#spans + 1] = { col, col + #value, chunk[2], chunk[3] }
      end
      col = col + #value
    end
  end
  local line = table.concat(parts)
  if opts and opts.width then
    line = line .. string.rep(" ", math.max(0, opts.width - vim.fn.strdisplaywidth(line)))
  end
  return line, spans
end

--- Measure the widest logical line, ignoring chunk styles.
---@param value string|base_tools.TextChunk[]
---@param maximum? integer
---@return integer
function M.max_width(value, maximum)
  if maximum and maximum <= 0 then
    return 0
  end
  local chunks = type(value) == "string" and { { value } } or value
  local widest, parts, count = 0, {}, 0
  -- Measure whole prefixes so tabs and combining characters span chunk boundaries.
  -- Double the interval for unusually long runs of zero-width characters.
  local threshold = maximum
  local function measure()
    widest = math.max(widest, vim.fn.strdisplaywidth(table.concat(parts)))
    return maximum and widest >= maximum
  end
  for _, chunk in ipairs(chunks) do
    for char in M.chars(chunk[1]) do
      if char == "\n" then
        if measure() then
          return maximum
        end
        parts, count, threshold = {}, 0, maximum
      else
        parts[#parts + 1] = char
        count = count + 1
        if threshold and count >= threshold then
          if measure() then
            return maximum
          end
          threshold = threshold * 2
        end
      end
    end
  end
  if measure() then
    return maximum
  end
  return widest
end

--- Wrap styled text without modifying the input. Preserve highlight and style identity.
---@param chunks base_tools.TextChunk[]
---@param width integer
---@param opts? {limit?:integer}
---@return base_tools.TextChunk[][]
function M.wrap_chunks(chunks, width, opts)
  local limit = opts and opts.limit
  if width <= 0 or (limit and limit <= 0) then
    return {}
  end
  local lines, line, visible = {}, {}, ""
  local function flush()
    lines[#lines + 1], line, visible = line, {}, ""
    return limit and #lines >= limit
  end
  for _, chunk in ipairs(chunks) do
    for char in M.chars(chunk[1]) do
      if char == "\n" then
        if flush() then
          return lines
        end
      else
        if vim.fn.strdisplaywidth(visible .. char) > width then
          if visible ~= "" and flush() then
            return lines
          end
          if vim.fn.strdisplaywidth(char) > width then
            char = "?"
          end
        end
        local last = line[#line]
        if last and last[2] == chunk[2] and last[3] == chunk[3] then
          last[1] = last[1] .. char
        else
          line[#line + 1] = { char, chunk[2], chunk[3] }
        end
        visible = visible .. char
      end
    end
  end
  flush()
  return lines
end

--- Fit styled text on one line, marking overflow or a newline with an ellipsis.
---@param chunks base_tools.TextChunk[]
---@param width integer
---@param opts? {ellipsis_hl?:any}
---@return base_tools.TextChunk[]
function M.clip_chunks(chunks, width, opts)
  if width <= 0 then
    return {}
  end
  local lines = M.wrap_chunks(chunks, width, { limit = 2 })
  if #lines == 1 then
    return lines[1]
  end
  local marker = vim.fn.strdisplaywidth("…") <= width and "…" or "."
  local remaining = width - vim.fn.strdisplaywidth(marker)
  local result = remaining > 0 and M.wrap_chunks(lines[1], remaining, { limit = 1 })[1] or {}
  local hl = opts and opts.ellipsis_hl
  local last = result[#result]
  if last and last[2] == hl and last[3] == nil then
    last[1] = last[1] .. marker
  else
    result[#result + 1] = { marker, hl }
  end
  return result
end

---@param value string
---@param width integer
---@param opts? {limit?:integer}
---@return string[]
function M.wrap(value, width, opts)
  local lines = {}
  for i, line in ipairs(M.wrap_chunks({ { value } }, width, opts)) do
    lines[i] = line[1] and line[1][1] or ""
  end
  return lines
end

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

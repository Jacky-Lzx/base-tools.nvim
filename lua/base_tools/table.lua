local text = require("base_tools.text")
local display_width = vim.fn.strdisplaywidth
local M = {}

---@class base_tools.TableColumn
---@field key string|integer
---@field header? string
---@field min_width? integer Narrowing limit, capped at the column's natural width. Defaults to the header width or one cell.
---@field priority? number Lower values narrow and disappear first.
---@field truncate? "start"|"end" Side from which to remove text. Defaults to "end".

---@class base_tools.TableOptions
---@field width integer Maximum line width in display cells.
---@field gap? integer Spaces between columns. Defaults to two.
---@field columns base_tools.TableColumn[]
---@field rows table[]

local function integer(value, minimum)
  return type(value) == "number" and value >= minimum and value % 1 == 0
end

local function cell(value)
  if value == nil then
    return ""
  end
  local kind = type(value)
  assert(kind == "string" or kind == "number" or kind == "boolean", "table cells must be strings, numbers or booleans")
  return (tostring(value):gsub("%c", " "))
end

local function fit(columns, limit, gap)
  local order, used = {}, 0
  for _, column in ipairs(columns) do
    column.width = column.natural
    if column.width > 0 then
      used = used + column.width + (#order == 0 and 0 or gap)
      order[#order + 1] = column
    end
  end
  if used <= limit then
    return
  end

  table.sort(order, function(a, b)
    if a.priority == b.priority then
      return a.index > b.index
    end
    return a.priority < b.priority
  end)
  for _, column in ipairs(order) do
    local removed = math.min(used - limit, math.max(0, column.width - column.minimum))
    column.width = column.width - removed
    used = used - removed
  end
  for i = 1, #order - 1 do
    if used <= limit then
      break
    end
    local column = order[i]
    used = used - column.width - gap
    column.width = 0
  end
  if used > limit then
    order[#order].width = limit
    return
  end

  -- A hidden column can free enough room to restore some remaining text.
  for i = #order, 1, -1 do
    local column = order[i]
    if column.width > 0 then
      local extra = math.min(limit - used, column.natural - column.width)
      column.width = column.width + extra
      used = used + extra
    end
  end
end

-- Accept one styled chunk per cell so clipping from either end keeps its group.
local function value(raw, styled)
  if styled and type(raw) == "table" then
    vim.validate("cell text", raw[1], "string")
    vim.validate("cell highlight", raw[2], "string", true)
    return cell(raw[1]), raw[2]
  end
  return cell(raw)
end

local function render_row(values, columns, gap, groups)
  local parts = {}
  for i, column in ipairs(columns) do
    if column.width > 0 then
      local clipped = text.clip(values[i], column.width, column.clip_options)
      local pad = string.rep(" ", column.width - display_width(clipped))
      if groups then
        if #parts > 0 then
          parts[#parts + 1] = gap
        end
        parts[#parts + 1] = { clipped, groups[i] }
        parts[#parts + 1] = { pad }
      else
        parts[#parts + 1] = clipped .. pad
      end
    end
  end
  if not groups then
    return (table.concat(parts, gap):gsub(" +$", ""))
  end
  local line, spans = text.flatten_chunks(parts)
  line = line:gsub(" +$", "")
  for i = #spans, 1, -1 do
    local span = spans[i]
    if span[1] < #line then
      span[2] = math.min(span[2], #line)
      break
    end
    spans[i] = nil
  end
  return line, spans
end

local function render(opts, styled)
  vim.validate("opts", opts, "table")
  assert(integer(opts.width, 0), "table width must be a nonnegative integer")
  local gap = opts.gap == nil and 2 or opts.gap
  assert(integer(gap, 0), "table gap must be a nonnegative integer")
  local separator
  if styled and opts.separator ~= nil then
    assert(type(opts.separator) == "string" or type(opts.separator) == "table", "invalid table separator")
    separator = { value(opts.separator, true) }
    gap = display_width(separator[1])
  end
  assert(vim.islist(opts.columns), "table columns must be a list")
  assert(vim.islist(opts.rows), "table rows must be a list")
  if opts.width == 0 or #opts.columns == 0 then
    return {}, {}
  end

  local columns, headers, rows = {}, {}, {}
  local styles = styled and {} or nil
  local header_groups = styled and {} or nil
  for i, spec in ipairs(opts.columns) do
    vim.validate("column", spec, "table")
    assert(type(spec.key) == "string" or integer(spec.key, 1), "table column key must be a string or positive integer")
    if not styled or type(spec.header) ~= "table" then
      vim.validate("header", spec.header, "string", true)
    end
    assert(spec.min_width == nil or integer(spec.min_width, 1), "table column min_width must be a positive integer")
    local priority = spec.priority == nil and 0 or spec.priority
    assert(type(priority) == "number" and math.abs(priority) < math.huge, "table column priority must be finite")
    assert(
      spec.truncate == nil or spec.truncate == "start" or spec.truncate == "end",
      "table column truncate must be 'start' or 'end'"
    )
    local label, group = value(spec.header, styled)
    headers[i] = label
    if header_groups then
      header_groups[i] = group
    end
    local natural = display_width(headers[i])
    columns[i] = {
      index = i,
      key = spec.key,
      natural = natural,
      minimum = spec.min_width or math.max(1, natural),
      priority = priority,
      clip_options = { side = spec.truncate or "end" },
    }
  end
  for i, row in ipairs(opts.rows) do
    vim.validate("row", row, "table")
    local values = {}
    if styles then
      styles[i] = {}
    end
    for j, column in ipairs(columns) do
      local text, group = value(row[column.key], styled)
      if styles then
        styles[i][j] = group
      end
      values[j] = text
      column.natural = math.max(column.natural, display_width(text))
    end
    rows[i] = values
  end

  fit(columns, opts.width, gap)
  local spaces = string.rep(" ", math.min(gap, opts.width))
  local between = separator or (styled and { spaces } or spaces)
  local lines, spans = {}, {}
  -- Decide header visibility with whitespace gaps, ignoring decorative separators.
  local header = render_row(headers, columns, spaces)
  if header ~= "" then
    if styled then
      lines[1], spans[1] = render_row(headers, columns, between, header_groups)
    else
      lines[1] = header
    end
  end
  for i, values in ipairs(rows) do
    local row = #lines + 1
    lines[row], spans[row] = render_row(values, columns, between, styles and styles[i])
  end
  return lines, spans
end

--- Format single-line scalar cells within a display width.
---@param opts base_tools.TableOptions
---@return string[] lines
function M.render(opts)
  return (render(opts, false))
end

--- Styled cells and headers accept {text, highlight}. A separator replaces the gap.
---@param opts {width:integer,columns:table[],rows:table[],gap?:integer,separator?:string|table}
---@return string[] lines
---@return table[] spans Per-row byte ranges for base_tools.renderer.
function M.render_chunks(opts)
  return render(opts, true)
end

return M

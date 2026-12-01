local clip = require("base_tools.text").clip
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

local function render_row(values, columns, gap)
  local parts = {}
  for i, column in ipairs(columns) do
    if column.width > 0 then
      local text = clip(values[i], column.width, column.clip_options)
      parts[#parts + 1] = text .. string.rep(" ", column.width - display_width(text))
    end
  end
  return (table.concat(parts, gap):gsub(" +$", ""))
end

---Format a table of single-line cells within a display width. Missing cells are empty.
---When only one column fits, the highest-priority column may narrow below its minimum.
---@param opts base_tools.TableOptions
---@return string[] lines
function M.render(opts)
  vim.validate("opts", opts, "table")
  assert(integer(opts.width, 0), "table width must be a nonnegative integer")
  local gap = opts.gap == nil and 2 or opts.gap
  assert(integer(gap, 0), "table gap must be a nonnegative integer")
  assert(vim.islist(opts.columns), "table columns must be a list")
  assert(vim.islist(opts.rows), "table rows must be a list")
  if opts.width == 0 or #opts.columns == 0 then
    return {}
  end

  local columns, headers, rows = {}, {}, {}
  for i, spec in ipairs(opts.columns) do
    vim.validate("column", spec, "table")
    assert(type(spec.key) == "string" or integer(spec.key, 1), "table column key must be a string or positive integer")
    vim.validate("header", spec.header, "string", true)
    assert(spec.min_width == nil or integer(spec.min_width, 1), "table column min_width must be a positive integer")
    local priority = spec.priority == nil and 0 or spec.priority
    assert(type(priority) == "number" and math.abs(priority) < math.huge, "table column priority must be finite")
    assert(
      spec.truncate == nil or spec.truncate == "start" or spec.truncate == "end",
      "table column truncate must be 'start' or 'end'"
    )
    headers[i] = cell(spec.header)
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
    for j, column in ipairs(columns) do
      local text = cell(row[column.key])
      values[j] = text
      column.natural = math.max(column.natural, display_width(text))
    end
    rows[i] = values
  end

  fit(columns, opts.width, gap)
  local separator = string.rep(" ", math.min(gap, opts.width))
  local lines = {}
  local header = render_row(headers, columns, separator)
  if header ~= "" then
    lines[1] = header
  end
  for _, row in ipairs(rows) do
    lines[#lines + 1] = render_row(row, columns, separator)
  end
  return lines
end

return M

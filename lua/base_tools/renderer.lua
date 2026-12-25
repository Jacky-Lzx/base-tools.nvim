local api = vim.api
local M = {}
local Renderer = {}
Renderer.__index = Renderer

--- Own the contents of a dedicated buffer and the marks in one namespace.
---@param opts {buf:integer, namespace:integer, modifiable?:boolean}
function M.new(opts)
  assert(opts.buf > 0 and opts.namespace > 0, "renderer requires a concrete buffer and namespace")
  return setmetatable({ buf = opts.buf, ns = opts.namespace, modifiable = opts.modifiable }, Renderer)
end

function Renderer:invalidate()
  self.lines, self.rows, self.tick = nil, nil, nil
end

local function apply(self, lines, rows, replace)
  local buf, ns = self.buf, self.ns
  if replace then
    api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  end
  for i, line in ipairs(lines) do
    local changed = replace or self.lines[i] ~= line
    if changed or not vim.deep_equal(self.rows[i], rows[i]) then
      if not replace then
        api.nvim_buf_clear_namespace(buf, ns, i - 1, i)
        if changed then
          api.nvim_buf_set_lines(buf, i - 1, i, false, { line })
        end
      end
      for _, span in ipairs(rows[i] or {}) do
        local opts = type(span[4]) == "table" and vim.tbl_extend("force", {}, span[4]) or { priority = span[4] }
        opts.end_col, opts.hl_group = span[2], span[3]
        api.nvim_buf_set_extmark(buf, ns, i - 1, span[1], opts)
      end
    end
  end
end

--- Frames are retained by reference. Pass fresh tables for changed rows.
---@param lines string[]
---@param rows? table<integer, table[]> Per-line {start_byte, end_byte, group, priority_or_options?} spans.
function Renderer:render(lines, rows)
  local buf = self.buf
  rows = rows or {}
  local replace = not self.lines or #lines ~= #self.lines or self.tick ~= api.nvim_buf_get_changedtick(buf)
  local original = vim.bo[buf].modifiable
  if not original and (replace or not vim.deep_equal(self.lines, lines)) then
    vim.bo[buf].modifiable = true
  end
  local ok, err = pcall(apply, self, lines, rows, replace)
  local final = self.modifiable
  if final == nil or not ok then
    final = original
  end
  if api.nvim_buf_is_valid(buf) and vim.bo[buf].modifiable ~= final then
    vim.bo[buf].modifiable = final
  end
  if not ok then
    self:invalidate()
    error(err, 0)
  end
  self.lines, self.rows, self.tick = lines, rows, api.nvim_buf_get_changedtick(buf)
end

return M

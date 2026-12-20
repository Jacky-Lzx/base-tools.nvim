local M = {}

local function summary(body, cells, fallback)
  local first = body:match("[^\r\n]+") or ""
  if first ~= body then
    first = first .. "…"
  end
  first = first:gsub("\t", " ")
  if fallback and vim.fn.strdisplaywidth(first) > cells then
    first = fallback:gsub("[\r\n\t]", " ")
  end
  -- Lua errors put the cause after a potentially long source path.
  local side = first:find(":%d+: ") and "start" or "end"
  return require("base_tools.text").clip(first, cells, { side = side })
end

---@private
function M.send(owner, defaults, message, level, opts)
  local prefix = owner .. ": "
  local body = tostring(message)
  if vim.startswith(body, prefix) then
    body = body:sub(#prefix + 1)
  elseif vim.startswith(body, owner .. " [") then
    prefix = owner .. " "
    body = body:sub(#prefix + 1)
  end

  local options = vim.tbl_extend("force", { title = owner, body = body }, defaults or {}, opts or {})
  options.source = owner
  local compact, limit, fallback = options.compact, options.max_width, options.fallback
  options.compact, options.max_width, options.fallback = nil, nil, nil
  local text = prefix .. body
  if compact then
    local cells = math.min(limit or vim.o.columns, vim.o.columns - 1)
    local width = vim.fn.strdisplaywidth(prefix)
    if width >= cells then
      text = require("base_tools.text").clip(prefix, cells)
    else
      text = prefix .. summary(body, cells - width, fallback)
    end
  end
  return vim.notify(text, level, options)
end

return M

local M = {}

---@class base_tools.Context
---@field private _notify? table
---@field private _owner string
---@field private _keymap_prefix? string
local Context = {}
Context.__index = Context

--- Create an error context shared by the modules a plugin uses.
---@param owner string Plugin name shown in diagnostics.
---@param opts? { notify?: table } Default notification options.
---@return base_tools.Context
function M.new(owner, opts)
  assert(type(owner) == "string" and owner:find("%S") and not owner:find("%c"), "Expected a plugin name")
  return setmetatable({ _owner = owner, _notify = opts and vim.deepcopy(opts.notify) }, Context)
end

---Derive notification defaults while keeping the owner and keymap prefix.
---@param opts table
---@return base_tools.Context
function Context:with_notify(opts)
  M.check(self, "context.with_notify", type(opts) == "table", "Expected notification options")
  local defaults = vim.tbl_extend("force", self._notify or {}, vim.deepcopy(opts))
  return setmetatable(vim.tbl_extend("force", {}, self, { _notify = defaults }), Context)
end

--- Derive a context with a keymap description prefix and the same diagnostic owner.
---@param prefix string Label without a trailing separator.
---@return base_tools.Context
function Context:with_keymap_prefix(prefix)
  M.check(
    self,
    "context.with_keymap_prefix",
    type(prefix) == "string" and prefix:find("%S") and not prefix:find("%c"),
    "Expected a non-empty keymap prefix"
  )
  return setmetatable(vim.tbl_extend("force", {}, self, { _keymap_prefix = prefix }), Context)
end

---@private
function M.keymap_desc(context, desc)
  local prefix = context and context._keymap_prefix
  if prefix and type(desc) == "string" and desc ~= "" then
    return ("[%s] %s"):format(prefix, desc)
  end
  return desc
end

--- Notify using the plugin name as the default title and the source.
---@param message any Message text or an error to format.
---@param level? integer One of vim.log.levels.
---@param opts? table Additional options passed to vim.notify, including title or body overrides.
function Context:notify(message, level, opts)
  return require("base_tools.notify").send(self._owner, self._notify, message, level, opts)
end

function Context:info(message, opts)
  return self:notify(message, vim.log.levels.INFO, opts)
end

function Context:warn(message, opts)
  return self:notify(message, vim.log.levels.WARN, opts)
end

function Context:error(message, opts)
  return self:notify(message, vim.log.levels.ERROR, opts)
end

---Send a Lua inspection with an optional short message for the native notifier.
---@param value any
---@param opts? { summary?: string, title?: string, [string]: any }
function Context:inspect(value, opts)
  local body = vim.inspect(value)
  local options = vim.tbl_extend("force", { filetype = "lua" }, opts or {}, { body = body })
  local summary = options.summary
  options.summary = nil
  return self:info(summary or body, options)
end

---Report a failed operation. Silent cancellation and success produce no notification.
function Context:notify_result(ok, err, level)
  if not ok and err then
    self:notify(err, level or vim.log.levels.ERROR)
  end
end

---@private
function M.format(context, operation, message)
  if context == nil then
    return message
  end
  assert(getmetatable(context) == Context, "Expected a base-tools context")
  return ("%s [%s]: %s"):format(context._owner, operation, tostring(message))
end

---@private
function M.check(context, operation, condition, message)
  if not condition then
    error(M.format(context, operation, message), context and 0 or 2)
  end
  return condition
end

local function check_without_context(condition, message, level)
  if not condition then
    error(message, level or 2)
  end
  return condition
end

-- Bind an operation once when validation crosses several private functions.
---@private
function M.checker(context, operation)
  if context == nil then
    return check_without_context
  end
  return function(condition, message)
    return M.check(context, operation, condition, message)
  end
end

local function native_result(context, operation, ok, ...)
  if not ok then
    error(M.format(context, operation, (...)), 0)
  end
  return ...
end

-- Wrap a native operation whose failure is managed by base-tools.
---@private
function M.call(context, operation, fn, ...)
  if context == nil then
    return fn(...)
  end
  return native_result(context, operation, pcall(fn, ...))
end

return M

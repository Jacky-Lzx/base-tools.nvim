---@class BaseTestAssertions
---@field truthy fun(value: any, message?: string)
---@field falsy fun(value: any, message?: string)
---@field is_nil fun(value: any, message?: string)
---@field not_nil fun(value: any, message?: string)
local M = {}

local function fail(message, detail)
  error((message and message .. "\n" or "") .. detail, 3)
end

---@param expected any
---@param actual any
---@param message? string
function M.eq(expected, actual, message)
  if not vim.deep_equal(expected, actual) then
    fail(message, "Expected: " .. vim.inspect(expected) .. "\nActual:   " .. vim.inspect(actual))
  end
end

---@param expected any
---@param actual any
---@param message? string
function M.ne(expected, actual, message)
  if vim.deep_equal(expected, actual) then
    fail(message, "Unexpected value: " .. vim.inspect(actual))
  end
end

---@param expected any
---@param actual any
---@param message? string
function M.same_ref(expected, actual, message)
  if not rawequal(expected, actual) then
    fail(message, "Expected identical references")
  end
end

for name, predicate in pairs({
  truthy = function(v)
    return v
  end,
  falsy = function(v)
    return not v
  end,
  is_nil = function(v)
    return v == nil
  end,
  not_nil = function(v)
    return v ~= nil
  end,
}) do
  M[name] = function(value, message)
    if not predicate(value) then
      fail(message, name .. " failed for " .. vim.inspect(value))
    end
  end
end

---@param expected string
---@param value any
---@param message? string
function M.type(expected, value, message)
  if type(value) ~= expected then
    fail(message, "Expected " .. expected .. ", got " .. type(value))
  end
end

---@param value string
---@param text string
---@param message? string
function M.contains(value, text, message)
  if not value:find(text, 1, true) then
    fail(message, vim.inspect(value) .. " does not contain " .. vim.inspect(text))
  end
end

---@param value string
---@param pattern string
---@param message? string
function M.matches(value, pattern, message)
  if not value:find(pattern) then
    fail(message, vim.inspect(value) .. " does not match " .. vim.inspect(pattern))
  end
end

---@param text string
---@param fn function
---@param message? string
function M.raises(text, fn, message)
  local ok, err = pcall(fn)
  if ok then
    fail(message, "Expected error containing " .. vim.inspect(text))
  end
  if not tostring(err):find(text, 1, true) then
    fail(message, "Expected error containing " .. vim.inspect(text) .. ", got " .. tostring(err))
  end
  return err
end

return M

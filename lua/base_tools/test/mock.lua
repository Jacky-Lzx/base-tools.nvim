---@class BaseTestMocks
local M = {}

---@class BaseTestSpy
---@field calls table[]
---@field restore fun(self: BaseTestSpy)
local Spy = {}
Spy.__index = Spy

function Spy:count()
  return #self.calls
end

local function replace(ctx, target, key, value)
  local original = rawget(target, key)
  local active = true
  rawset(target, key, value)
  local function restore()
    if active then
      active = false
      rawset(target, key, original)
    end
  end
  ctx:defer(restore)
  return restore
end

---@param target table
---@param key any
---@param fn? function
---@return BaseTestSpy
function M:stub(target, key, fn)
  local spy = setmetatable({ calls = {} }, Spy)
  spy.restore = replace(self, target, key, function(...)
    table.insert(spy.calls, { n = select("#", ...), ... })
    if fn then
      return fn(...)
    end
  end)
  return spy
end

---@param target table
---@param key any
---@return BaseTestSpy
function M:spy(target, key)
  assert(type(target[key]) == "function", "Expected a function to spy on")
  return self:stub(target, key, target[key])
end

---@param name string
---@param module any
function M:mock_module(name, module)
  replace(self, package.loaded, name, module)
end

return M

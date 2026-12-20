local test = require("base_tools.test")
local serialize = require("base_tools.serialize")

local function copy(value)
  return serialize.decode(serialize.encode(value))
end

test.it("round trips scalar values and binary strings", function()
  assert(copy(nil) == nil)
  for _, value in ipairs({ false, true, 0, -1, math.pi, math.huge, -math.huge, '"\n\0\255123' }) do
    assert(copy(value) == value)
  end
  local nan = copy(0 / 0)
  assert(nan ~= nan)
end)

test.it("preserves cycles, aliases and table keys without metatables", function()
  local key = {}
  local value = setmetatable({ key = key, alias = key }, { __index = print })
  value[key] = value
  local result = copy(value)
  assert(result.key ~= key and result.key == result.alias)
  assert(result[result.key] == result and getmetatable(result) == nil)
end)

test.it("copies recursive closures and shares mutable cells only within the copy", function()
  local count = 0
  local function add(n)
    if n > 0 then
      count = count + 1
      add(n - 1)
    end
  end
  local function read()
    return count
  end
  local result = copy({ add = add, alias = add, read = read })
  assert(result.add == result.alias and result.read() == 0)
  result.add(3)
  assert(result.read() == 3 and read() == 0)
end)

test.it("rejects unsupported captures and invalid chunks", function()
  local native = print
  local ok, err = pcall(serialize.encode, function()
    native()
  end)
  assert(not ok and tostring(err):find("C function", 1, true))
  assert(not pcall(serialize.encode, coroutine.create(function() end)))
  assert(not pcall(serialize.encode, vim.NIL))
  assert(not pcall(serialize.decode, "return ("))
end)

test.run()

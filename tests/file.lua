local test = dofile("tests/support.lua")
local file = require("base_tools.file")

test.run("base-tools.file reads a bounded regular-file prefix", function()
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  local path = root .. "/sample"
  local handle = assert(io.open(path, "wb"))
  assert(handle:write("a\0bc"))
  handle:close()

  local function read(filename, limit)
    local result
    file.read_prefix(filename, limit, function(...)
      test.eq(false, vim.in_fast_event())
      result = { ... }
    end)
    assert(vim.wait(1000, function()
      return result ~= nil
    end, 1))
    return result
  end

  test.eq({ [2] = "a\0b", [3] = true }, read(path, 3))
  test.eq({ [2] = "a\0bc", [3] = false }, read(path, 4))
  test.eq({ [2] = "", [3] = true }, read(path, 0))
  local directory, missing = read(root, 1), read(root .. "/missing", 1)
  test.eq("string", type(directory[1]))
  test.eq("string", type(missing[1]))
  test.eq(nil, directory[2])
  test.eq(nil, missing[2])
  vim.fn.delete(root, "rf")
end)

test.run("base-tools.file cancellation closes descriptors and suppresses queued results", function()
  local uv = vim.uv
  local open, stat, read, close = uv.fs_open, uv.fs_fstat, uv.fs_read, uv.fs_close
  local opened, stated, reading
  local closed, calls = {}, 0
  local ok, err = pcall(function()
    uv.fs_open = function(_, _, _, callback)
      opened = callback
    end
    uv.fs_fstat = function(_, callback)
      stated = callback
    end
    uv.fs_read = function(_, _, _, callback)
      reading = callback
    end
    uv.fs_close = function(fd)
      closed[#closed + 1] = fd
    end

    local function start()
      return file.read_prefix("sample", 1, function()
        calls = calls + 1
      end)
    end

    local before_open = start()
    before_open()
    opened(nil, 11)
    test.eq(nil, stated)

    local before_read = start()
    opened(nil, 12)
    before_read()
    stated(nil, { type = "file", size = 1 })
    test.eq(nil, reading)

    local before_delivery = start()
    opened(nil, 13)
    stated(nil, { type = "file", size = 1 })
    reading(nil, "a")
    before_delivery()
    before_delivery()
  end)
  uv.fs_open, uv.fs_fstat, uv.fs_read, uv.fs_close = open, stat, read, close
  assert(ok, err)
  test.eq({ 11, 12, 13 }, closed)
  local drained = false
  vim.schedule(function()
    drained = true
  end)
  assert(vim.wait(1000, function()
    return drained
  end, 1))
  test.eq(0, calls)
end)

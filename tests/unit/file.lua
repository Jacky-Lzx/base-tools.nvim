vim.opt.rtp:prepend(vim.fn.getcwd())
local test = require("base_tools.test")
local file = require("base_tools.file")

test.it("base-tools.file reads exact bytes and reports missing files", function()
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  local path, empty = root .. "/sample", root .. "/empty"
  local bytes = "a\r\nb\0c\r非\n"
  assert(file.write_exclusive(path, bytes))
  assert(file.write_exclusive(empty, ""))
  test.eq(bytes, file.read_all(path))
  test.eq("", file.read_all(empty))
  local missing, err = file.read_all(root .. "/missing")
  test.eq(nil, missing)
  test.eq("string", type(err))
  vim.fn.delete(root, "rf")
end)

test.it("base-tools.file reads a bounded regular-file prefix", function()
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

test.it("base-tools.file cancellation closes descriptors and suppresses queued results", function()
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

test.it("base-tools.file creates empty and binary files without overwriting", function()
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  local path, empty = root .. "/sample", root .. "/empty"
  test.eq(true, file.write_exclusive(path, "a\0b", { mode = 420 }))
  test.eq(true, file.write_exclusive(empty, ""))
  test.eq(0, vim.uv.fs_stat(empty).size)
  local overwritten, _, code = file.write_exclusive(path, "new")
  test.eq(nil, overwritten)
  test.eq("EEXIST", code)
  local handle = assert(io.open(path, "rb"))
  test.eq("a\0b", handle:read("*a"))
  handle:close()
  vim.fn.delete(root, "rf")
end)

test.it("base-tools.file handles short writes and removes failed exclusive files", function()
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  local uv = vim.uv
  local write, sync, close = uv.fs_write, uv.fs_fsync, uv.fs_close
  local ok, err = xpcall(function()
    uv.fs_write = function(fd, data, offset)
      return write(fd, data:sub(1, 2), offset)
    end
    local path = root .. "/short"
    test.eq(true, file.write_exclusive(path, "a\0bcd"))
    local handle = assert(io.open(path, "rb"))
    test.eq("a\0bcd", handle:read("*a"))
    handle:close()

    uv.fs_write = function()
      return 0
    end
    local written, failure = file.write_exclusive(root .. "/zero", "lost")
    test.eq(nil, written)
    test.eq("zero-byte write", failure)
    test.eq(nil, uv.fs_lstat(root .. "/zero"))

    uv.fs_write = write
    uv.fs_fsync = function()
      return nil, "sync failed", "EIO"
    end
    local synced, sync_error, sync_code = file.write_exclusive(root .. "/sync", "lost")
    test.eq(nil, synced)
    test.eq("sync failed", sync_error)
    test.eq("EIO", sync_code)
    test.eq(nil, uv.fs_lstat(root .. "/sync"))

    uv.fs_fsync = sync
    uv.fs_close = function(fd)
      assert(close(fd))
      return nil, "close failed", "EIO"
    end
    local closed, close_error, close_code = file.write_exclusive(root .. "/close", "lost")
    test.eq(nil, closed)
    test.eq("close failed", close_error)
    test.eq("EIO", close_code)
    test.eq(nil, uv.fs_lstat(root .. "/close"))
  end, debug.traceback)
  uv.fs_write, uv.fs_fsync, uv.fs_close = write, sync, close
  vim.fn.delete(root, "rf")
  assert(ok, err)
end)

test.it("base-tools.file atomically replaces files through a sibling temporary", function()
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  local path, created = root .. "/sample", root .. "/created"
  local handle = assert(io.open(path, "wb"))
  assert(handle:write("old"))
  handle:close()

  local uv = vim.uv
  local rename = uv.fs_rename
  local sources, targets = {}, {}
  local ok, err = xpcall(function()
    uv.fs_rename = function(from, to)
      sources[#sources + 1], targets[#targets + 1] = from, to
      return rename(from, to)
    end
    test.eq(true, file.write_atomic(path, "a\0b"))
    test.eq(true, file.write_atomic(created, ""))
  end, debug.traceback)
  uv.fs_rename = rename
  assert(ok, err)

  test.eq({ path, created }, targets)
  for index, source in ipairs(sources) do
    test.eq(root, vim.fs.dirname(source))
    assert(vim.fs.basename(source):match("^" .. vim.fs.basename(targets[index]) .. "%.tmp%-%d+%-%d+$"))
  end
  test.eq(2, #vim.fn.glob(root .. "/*", false, true))
  test.eq("a\0b", assert(io.open(path, "rb")):read("*a"))
  test.eq(0, uv.fs_stat(created).size)
  vim.fn.delete(root, "rf")
end)

test.it("base-tools.file keeps destinations and removes temporaries on failed replacement", function()
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  local path = root .. "/sample"
  local handle = assert(io.open(path, "wb"))
  assert(handle:write("old"))
  handle:close()

  local uv = vim.uv
  local rename, sync = uv.fs_rename, uv.fs_fsync
  local ok, err = xpcall(function()
    uv.fs_fsync = function()
      return nil, "sync failed", "EIO"
    end
    local written, message, code = file.write_atomic(path, "new")
    test.eq(nil, written)
    test.eq("sync failed", message)
    test.eq("EIO", code)
    test.eq(0, #vim.fn.glob(root .. "/*.tmp-*", false, true))
    uv.fs_fsync = sync

    local temporary
    uv.fs_rename = function(from)
      temporary = from
      return nil, "rename failed", "EIO"
    end
    local replaced, replace_error, replace_code = file.write_atomic(path, "new")
    test.eq(nil, replaced)
    test.eq("rename failed", replace_error)
    test.eq("EIO", replace_code)
    assert(temporary:match("%.tmp%-%d+%-%d+$"))
    test.eq(nil, uv.fs_lstat(temporary))
    test.eq(0, #vim.fn.glob(root .. "/*.tmp-*", false, true))
    local value = assert(io.open(path, "rb"))
    test.eq("old", value:read("*a"))
    value:close()
  end, debug.traceback)
  uv.fs_rename, uv.fs_fsync = rename, sync
  vim.fn.delete(root, "rf")
  assert(ok, err)
end)

test.it("base-tools.file handles JSON values and preserves files on encoding failure", function()
  local path = vim.fn.tempname()
  local missing, err = file.read_json(path)
  test.eq(nil, missing)
  assert(err)
  for _, value in ipairs({ { name = "中文", files = { "a" } }, false, vim.NIL }) do
    assert(file.write_json_atomic(path, value))
    test.eq(value, file.read_json(path))
  end
  local written, encode_err = file.write_json_atomic(path, function() end)
  test.eq(nil, written)
  assert(encode_err)
  test.eq(vim.NIL, file.read_json(path))
  assert(file.write_atomic(path, "{"))
  local invalid, decode_err = file.read_json(path)
  test.eq(nil, invalid)
  assert(decode_err)
  vim.fn.delete(path)
end)

test.it("JSON formatting options are independent and preserve native values", function(t)
  local path = t:tempdir() .. "/data.json"
  local value = { z = { 3, 1, 2 }, a = { z = vim.NIL, a = false } }
  local function write(data, opts)
    assert(file.write_json_atomic(path, data, opts))
    test.eq(vim.json.decode(vim.json.encode(data)), file.read_json(path))
    return (file.read_all(path))
  end
  test.eq(vim.json.encode(value), write(value))
  test.eq("false\n", write(false, { trailing_newline = true }))
  test.eq("[\n    2,\n    1\n]", write({ 2, 1 }, { indent = 4 }))
  test.eq('{"a":{"a":false,"z":null},"z":[3,1,2]}', write(value, { indent = 0, sort_keys = true }))
  local opts = { indent = 2, sort_keys = true, trailing_newline = true }
  test.eq('{\n  "a": [\n    3,\n    1\n  ],\n  "z": {}\n}\n', write({ z = vim.empty_dict(), a = { 3, 1 } }, opts))
  write({ ['a"\\'] = "中文\n", empty = {}, sparse = { [3] = "x" }, mixed = { [2] = true, x = vim.NIL } }, opts)
  local before = file.read_all(path)
  for _, invalid in ipairs({ { indent = -1 }, { indent = 1.5 }, { sort_keys = 1 }, { trailing_newline = "yes" } }) do
    local ok, err = file.write_json_atomic(path, value, invalid)
    assert(not ok and err)
    test.eq(before, file.read_all(path))
  end
end)

test.it("base-tools.file limits stale cleanup to selected temporary files", function()
  local root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  local live = file.temporary_path(root, ".vim")
  assert(file.write_exclusive(live, ""))
  local job = vim.fn.jobstart({ "sh", "-c", "exit 0" })
  local pid = vim.fn.jobpid(job)
  vim.fn.jobwait({ job })
  local tag = ".tmp-" .. pid .. "-1"
  local stale = { tag .. ".vim", tag .. ".23e+14.vim", "state.json" .. tag }
  local keep = { tag .. ".txt", "other.json" .. tag, ".tmp-0-1.vim", tag .. "junk.vim" }
  for _, name in ipairs(vim.list_extend(vim.deepcopy(stale), keep)) do
    assert(file.write_exclusive(root .. "/" .. name, ""))
  end
  test.eq(0, file.clean_temporaries(root, {}))
  test.eq(
    #stale,
    file.clean_temporaries(root, {
      suffix = ".vim",
      atomic_target = function(name)
        return name == "state.json"
      end,
    })
  )
  for _, name in ipairs(keep) do
    assert(vim.uv.fs_stat(root .. "/" .. name))
  end
  assert(vim.uv.fs_stat(live))
  vim.fn.delete(root, "rf")
end)

test.it("base-tools.file creates private directories and respects existing paths", function()
  local root = vim.fn.tempname()
  local path = root .. "/nested/state"
  assert(file.ensure_directory(path))
  test.eq("rwx------", vim.fn.getfperm(path))
  assert(file.ensure_directory(path, { mode = 493 }))
  test.eq("rwx------", vim.fn.getfperm(path))
  assert(file.write_exclusive(path .. "/file", ""))
  local created, err = file.ensure_directory(path .. "/file")
  test.eq(nil, created)
  assert(err)
  vim.fn.delete(root, "rf")
end)

test.run()

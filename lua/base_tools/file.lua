local uv = vim.uv
local M = {}

---Create missing directories without changing existing permissions.
---@param path string
---@param opts? { mode?: integer } Defaults to 0700, subject to umask.
---@return true? created
---@return string? error
function M.ensure_directory(path, opts)
  assert(type(path) == "string" and path ~= "" and not path:find("\0", 1, true), "expected a non-empty path")
  local mode = opts and opts.mode or 448
  assert(type(mode) == "number" and mode >= 0 and mode <= 4095 and mode % 1 == 0, "expected a file permission mode")
  if vim.fn.isdirectory(path) == 1 then
    return true
  end
  ---@diagnostic disable-next-line: param-type-mismatch
  local ok, result = pcall(vim.fn.mkdir, path, "p", mode)
  if (ok and result == 1) or vim.fn.isdirectory(path) == 1 then
    return true
  end
  return nil, ok and ("cannot create directory: " .. path) or tostring(result)
end

--- Read a file synchronously without translating line endings or zero bytes.
---@param path string
---@return string? data
---@return string? error
function M.read_all(path)
  assert(type(path) == "string" and path ~= "" and not path:find("\0", 1, true), "expected a non-empty path")
  local handle, open_err = io.open(path, "rb")
  if not handle then
    return nil, open_err
  end

  local data, read_err = handle:read("*a")
  local closed, close_err = handle:close()
  if not data then
    return nil, read_err
  end
  if not closed then
    return nil, close_err
  end
  return data
end

--- Read up to max_bytes from a regular file without blocking the editor.
--- The callback runs on Neovim's main loop. Cancelling suppresses delivery and
--- stops the remaining I/O stages once the in-flight stage returns.
---@param path string
---@param max_bytes integer
---@param callback fun(err: string?, data: string?, truncated: boolean?)
---@return fun() cancel
function M.read_prefix(path, max_bytes, callback)
  assert(type(path) == "string" and path ~= "" and not path:find("\0", 1, true), "expected a non-empty path")
  assert(
    type(max_bytes) == "number" and max_bytes >= 0 and max_bytes < math.huge and max_bytes % 1 == 0,
    "expected a nonnegative byte limit"
  )
  assert(type(callback) == "function", "expected a callback")

  local cancelled = false
  local function finish(err, data, truncated)
    vim.schedule(function()
      if not cancelled then
        callback(err, data, truncated)
      end
    end)
  end

  uv.fs_open(path, uv.constants.O_RDONLY + uv.constants.O_NONBLOCK, 0, function(open_err, fd)
    if not fd then
      finish(open_err)
      return
    end
    if cancelled then
      uv.fs_close(fd)
      return
    end

    uv.fs_fstat(fd, function(stat_err, stat)
      if cancelled then
        uv.fs_close(fd)
        return
      end
      if not stat or stat.type ~= "file" then
        uv.fs_close(fd)
        finish(stat_err or "not a regular file")
        return
      end

      local length = math.min(stat.size, max_bytes)
      if length == 0 then
        uv.fs_close(fd)
        finish(nil, "", stat.size > 0)
        return
      end
      uv.fs_read(fd, length, 0, function(read_err, data)
        uv.fs_close(fd)
        if data then
          finish(nil, data, stat.size > #data)
        else
          finish(read_err)
        end
      end)
    end)
  end)

  return function()
    cancelled = true
  end
end

local function write_and_sync(fd, data)
  local offset = 0
  while offset < #data do
    local count, err, code = uv.fs_write(fd, data:sub(offset + 1), offset)
    if not count then
      return nil, err, code
    end
    if count <= 0 then
      return nil, "zero-byte write"
    end
    offset = offset + count
  end
  return uv.fs_fsync(fd)
end

--- Create and synchronize a file, refusing to replace an existing entry.
--- On write, sync or close failure, attempt to remove the newly created file.
---@param path string
---@param data string Raw file contents
---@param opts? { mode?: integer } Creation permissions, default 0600, subject to the process umask
---@return true? written
---@return string? error
---@return string? code libuv error code when available
function M.write_exclusive(path, data, opts)
  assert(type(path) == "string" and path ~= "" and not path:find("\0", 1, true), "expected a non-empty path")
  assert(type(data) == "string", "expected file contents as a string")
  assert(opts == nil or type(opts) == "table", "expected write options")
  local mode = opts and opts.mode
  if mode == nil then
    mode = 384
  end
  assert(type(mode) == "number" and mode >= 0 and mode <= 4095 and mode % 1 == 0, "expected a file permission mode")

  local fd, open_err, open_code = uv.fs_open(path, "wx", mode)
  if not fd then
    return nil, open_err, open_code
  end

  local ok, written, write_err, write_code = pcall(write_and_sync, fd, data)
  local closed, close_err, close_code = uv.fs_close(fd)
  if ok and written and closed then
    return true
  end

  local err, code = write_err, write_code
  if not ok then
    err = tostring(written)
  elseif written then
    err, code = close_err, close_code
  end
  local removed, remove_err, remove_code = uv.fs_unlink(path)
  if not removed and remove_code ~= "ENOENT" then
    err = ("%s. Could not remove %s: %s"):format(err, path, remove_err)
  end
  return nil, err, code
end

local function temporary_tag()
  return ".tmp-" .. uv.os_getpid() .. "-" .. ("%d"):format(uv.hrtime())
end

---Generate a candidate path without reserving it. Create with write_exclusive.
---@param directory string
---@param suffix string
---@return string
function M.temporary_path(directory, suffix)
  assert(type(suffix) == "string" and suffix:match("^%.[%w_.-]+$"), "expected a dotted suffix")
  return vim.fs.joinpath(directory, temporary_tag() .. suffix)
end

---@param name string
---@param opts base_tools.CleanTemporaryOptions
---@return integer?
local function temporary_owner(name, opts)
  local target, pid = name:match("^(.+)%.tmp%-(%d+)%-%d+$")
  if target and opts.atomic_target and opts.atomic_target(target) then
    return tonumber(pid)
  end
  local suffix = opts.suffix
  if suffix and name:sub(-#suffix) == suffix then
    local stem = name:sub(1, -#suffix - 1)
    -- Older callers used tostring(hrtime()), which can use scientific notation.
    pid = stem:match("^%.tmp%-(%d+)%-%d+$") or stem:match("^%.tmp%-(%d+)%-%d+%.?%d*e%+%d+$")
    return tonumber(pid or "")
  end
end

---@class base_tools.CleanTemporaryOptions
---@field suffix? string Exact suffix of temporary_path files to consider
---@field atomic_target? fun(name: string): boolean Accept an atomic write destination basename

---Remove only selected regular files whose owner is confirmed absent.
---@param directory string
---@param opts base_tools.CleanTemporaryOptions
---@return integer removed
function M.clean_temporaries(directory, opts)
  local process = require("base_tools.process")
  local removed = 0
  for name, kind in vim.fs.dir(directory) do
    if kind == "file" then
      local pid = temporary_owner(name, opts)
      if pid and pid > 0 and pid <= 2147483647 and process.is_alive(pid) == false then
        if uv.fs_unlink(vim.fs.joinpath(directory, name)) then
          removed = removed + 1
        end
      end
    end
  end
  return removed
end

--- Write and synchronize a file by renaming a sibling temporary into place.
--- Existing destinations are replaced, so readers see the old or the new file
--- rather than a partial write. On failure the temporary is removed and the
--- destination is left unchanged unless the rename already succeeded.
--- Create parent directories separately.
---@param path string
---@param data string Raw file contents
---@param opts? { mode?: integer } Permissions for a new file, default 0600, subject to the process umask
---@return true? written
---@return string? error
---@return string? code libuv error code when available
function M.write_atomic(path, data, opts)
  assert(type(path) == "string" and path ~= "" and not path:find("\0", 1, true), "expected a non-empty path")
  local temporary = path .. temporary_tag()
  local written, err, code = M.write_exclusive(temporary, data, opts)
  if not written then
    return nil, err, code
  end

  local renamed, rename_err, rename_code = uv.fs_rename(temporary, path)
  if not renamed then
    uv.fs_unlink(temporary)
    return nil, rename_err, rename_code
  end
  return true
end

---Read one JSON value. A decoded false is a successful result.
---@param path string
---@return any value
---@return string? error
function M.read_json(path)
  local data, err = M.read_all(path)
  if not data then
    return nil, err
  end
  local ok, value = pcall(vim.json.decode, data)
  if not ok then
    return nil, tostring(value)
  end
  return value
end

---@class base_tools.JsonWriteOptions
---@field mode? integer File permissions, default 0600 before umask.
---@field indent? integer Spaces per level. Zero or omitted keeps compact output.
---@field sort_keys? boolean Sort object keys recursively.
---@field trailing_newline? boolean Append one LF.

local function format_json(value, step, sort_keys, prefix)
  if type(value) ~= "table" or next(value) == nil then
    return vim.json.encode(value)
  end
  local list = vim.islist(value)
  local open, close = list and "[" or "{", list and "]" or "}"
  local newline = step == "" and "" or "\n"
  local child = prefix .. step
  local parts = {}
  if list then
    for i, item in ipairs(value) do
      parts[i] = child .. format_json(item, step, sort_keys, child)
    end
  else
    local keys = vim.tbl_keys(value)
    if sort_keys then
      table.sort(keys)
    end
    local colon = step == "" and ":" or ": "
    for i, key in ipairs(keys) do
      parts[i] = child .. vim.json.encode(key) .. colon .. format_json(value[key], step, sort_keys, child)
    end
  end
  return open .. newline .. table.concat(parts, "," .. newline) .. newline .. prefix .. close
end

---@param opts base_tools.JsonWriteOptions
local function encode_json(value, opts)
  local indent = opts.indent
  assert(
    indent == nil or (type(indent) == "number" and indent >= 0 and indent % 1 == 0),
    "expected a nonnegative integer indent"
  )
  assert(opts.sort_keys == nil or type(opts.sort_keys) == "boolean", "expected boolean sort_keys")
  assert(opts.trailing_newline == nil or type(opts.trailing_newline) == "boolean", "expected boolean trailing_newline")
  local data = vim.json.encode(value)
  if (indent or 0) > 0 or opts.sort_keys then
    -- Let the native codec decide how to represent sparse arrays, mixed keys and nulls.
    data = format_json(vim.json.decode(data), string.rep(" ", indent or 0), opts.sort_keys, "")
  end
  return opts.trailing_newline and data .. "\n" or data
end

---Encode before touching the destination.
---@param path string
---@param value any
---@param opts? base_tools.JsonWriteOptions
---@return true? written
---@return string? error
---@return string? code
function M.write_json_atomic(path, value, opts)
  local ok, data = pcall(encode_json, value, opts or {})
  if not ok then
    return nil, tostring(data)
  end
  return M.write_atomic(path, data, opts)
end

return M

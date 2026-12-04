local uv = vim.uv
local M = {}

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

return M

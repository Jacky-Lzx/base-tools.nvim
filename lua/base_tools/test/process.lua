local M = {}

-- Snapshot descendants before stopping their parent. A PTY or detached worker
-- may have started its own session and escaped the original process group.
function M.stop(pid)
  local ok, result = pcall(function()
    return vim.system({ "ps", "-axo", "pid=,ppid=" }, { text = true }):wait(2000)
  end)
  local children = {}
  if ok and result.code == 0 then
    for child, parent in result.stdout:gmatch("(%d+)%s+(%d+)") do
      parent = tonumber(parent)
      children[parent] = children[parent] or {}
      table.insert(children[parent], tonumber(child))
    end
  end
  local function kill(id)
    for _, child in ipairs(children[id] or {}) do
      kill(child)
    end
    vim.uv.kill(id, 9)
  end
  kill(pid)
end

function M.run(argv, opts, timeout)
  local result
  local proc = vim.system(argv, vim.tbl_extend("force", opts, { text = true, detach = true }), function(r)
    result = r
  end)
  local finished = vim.wait(timeout, function()
    return result ~= nil
  end, 10)
  if not finished then
    M.stop(proc.pid)
    vim.wait(2000, function()
      return result ~= nil
    end, 10)
    return {
      code = 124,
      stdout = result and result.stdout or "",
      stderr = "Timeout or interruption: " .. table.concat(argv, " "),
    }
  end
  return result
end
return M

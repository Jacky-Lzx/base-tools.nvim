---Run asynchronous subprocesses with a shared cancellation lifetime.
local Context = require("base_tools.context")
local M = {}

---Probe a positive process ID without sending a signal.
---@param pid integer
---@return boolean? alive Only false when the process is known to be absent.
---@return string? error
function M.is_alive(pid)
  assert(type(pid) == "number" and pid > 0 and pid <= 2147483647 and pid % 1 == 0, "expected a positive process ID")
  local ok, result, err, code = pcall(vim.uv.kill, pid, 0)
  if not ok then
    return nil, tostring(result)
  end
  if result == 0 then
    return true
  end
  if code == "ESRCH" then
    return false
  end
  return nil, err
end

---@class base_tools.ProcessGroup
---@field cancelled boolean Whether the group has been closed.
---@field private context? base_tools.Context
---@field private processes table<vim.SystemObj, true>
local Group = {}
Group.__index = Group

---Run a subprocess and deliver its result on Neovim's main loop.
---A launch error is delivered as the second callback argument.
---Killing the returned process still delivers its result while the group is open.
---@param argv string[]
---@param opts vim.SystemOpts?
---@param callback fun(result: vim.SystemCompleted?, launch_error?: string)
---@return vim.SystemObj? process Nil on launch failure or if the group is closed.
function Group:run(argv, opts, callback)
  if self.cancelled then
    return nil
  end

  local process
  local function complete(result, launch_error)
    vim.schedule(function()
      if process then
        self.processes[process] = nil
      end
      if not self.cancelled then
        callback(result, launch_error)
      end
    end)
  end

  local ok, value = pcall(vim.system, argv, opts, complete)
  if ok then
    process = value
    self.processes[process] = true
    return process
  end
  complete(nil, Context.format(self.context, "process.run", tostring(value)))
  return nil
end

---Terminate running subprocesses and invalidate queued completion callbacks.
function Group:close()
  self.cancelled = true
  for process in pairs(self.processes) do
    if not process:is_closing() then
      process:kill(15)
    end
  end
  self.processes = {}
end

---@param opts? { context?: base_tools.Context }
---@return base_tools.ProcessGroup group
function M.new(opts)
  return setmetatable({ cancelled = false, processes = {}, context = opts and opts.context }, Group)
end

return M

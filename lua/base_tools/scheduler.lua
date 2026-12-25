local Timer = require("base_tools.timer")
local M = {}

local function now()
  return vim.uv.hrtime() / 1e6
end

local function check_delay(ms)
  assert(type(ms) == "number" and ms >= 0 and ms < math.huge, "expected a finite non-negative delay in ms")
end

---@class base_tools.Scheduler
---@field request fun(self: base_tools.Scheduler) Queue a rate-limited call on the main loop.
---@field cancel fun(self: base_tools.Scheduler) Drop pending work without interrupting a running callback.
---@field close fun(self: base_tools.Scheduler) Permanently stop scheduling and release the timer.

---@param opts { callback: fun(): number?, interval?: number, context?: base_tools.Context }
---@return base_tools.Scheduler
function M.new(opts)
  local callback, interval = opts.callback, opts.interval
  assert(type(callback) == "function", "scheduler callback must be a function")
  if interval == nil then
    interval = 0
  end
  check_delay(interval)
  local timer = Timer.new({ context = opts.context })
  local self = {}
  local closed, running, dirty, cancelled = false, false, false, false
  local last, due = -math.huge, nil
  local wake

  local function arm(at)
    due = at
    timer:start(math.max(0, math.ceil(at - now())), wake)
  end

  function wake()
    -- libuv's cached clock may fire before the monotonic deadline.
    if now() < due then
      arm(due)
      return
    end
    due, last = nil, now()
    running, dirty, cancelled = true, false, false
    local ok, delay = xpcall(callback, debug.traceback)
    running = false
    if not ok then
      dirty = false
      error(delay)
    end
    if dirty then
      arm(last + interval)
    elseif not cancelled and delay ~= nil then
      check_delay(delay)
      arm(now() + delay)
    end
  end

  function self:request()
    if closed or dirty then
      return
    end
    dirty = true
    if not running then
      arm(last + interval)
    end
  end

  function self:cancel()
    timer:cancel()
    dirty, cancelled, due = false, true, nil
  end

  function self:close()
    self:cancel()
    closed = true
    timer:close()
  end

  return self
end

return M

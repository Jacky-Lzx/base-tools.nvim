local Timer = require("base_tools.timer")
local M = {}

local function now()
  return vim.uv.hrtime() / 1e6
end

local function check_delay(ms)
  assert(type(ms) == "number" and ms >= 0 and ms < math.huge, "expected a finite non-negative delay in ms")
end

---@class base_tools.Scheduler
---@field request fun(self: base_tools.Scheduler, delay_ms?: number) Queue a rate-limited call on the main loop.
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
  local closed, running, requested_at, cancelled = false, false, nil, false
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
    running, requested_at, cancelled = true, nil, false
    local ok, delay = xpcall(callback, debug.traceback)
    running = false
    if not ok then
      requested_at = nil
      error(delay)
    end
    if requested_at then
      arm(requested_at)
    elseif not cancelled and delay ~= nil then
      check_delay(delay)
      arm(now() + delay)
    end
  end

  function self:request(delay_ms)
    if closed then
      return
    end
    if delay_ms == nil then
      delay_ms = 0
    end
    check_delay(delay_ms)
    local at = math.max(last + interval, now() + delay_ms)
    -- External requests replace an automatic wake, but never postpone one another.
    if requested_at and requested_at <= at then
      return
    end
    requested_at = at
    if not running then
      arm(at)
    end
  end

  function self:cancel()
    timer:cancel()
    requested_at, cancelled, due = nil, true, nil
  end

  function self:close()
    self:cancel()
    closed = true
    timer:close()
  end

  return self
end

return M

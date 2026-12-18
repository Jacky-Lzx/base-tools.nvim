---@class BaseTestAsync
local M = {}

---@class BaseTestWaitOptions
---@field timeout? integer
---@field interval? integer
---@field message? string

---@param predicate fun(): boolean
---@param opts? BaseTestWaitOptions
function M.wait(predicate, opts)
  opts = opts or {}
  local ok, reason = vim.wait(opts.timeout or 1000, predicate, opts.interval or 10)
  if not ok then
    error(opts.message or (reason == -2 and "Wait interrupted" or "Timed out waiting for condition"), 2)
  end
end

---@param check fun()
---@param opts? BaseTestWaitOptions
function M.eventually(check, opts)
  opts = opts or {}
  local last
  local ok = vim.wait(opts.timeout or 1000, function()
    local passed, err = pcall(check)
    last = err
    return passed
  end, opts.interval or 10)
  if not ok then
    error((opts.message or "Assertion timed out") .. "\n" .. tostring(last), 2)
  end
end

return M

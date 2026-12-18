local reporter = require("base_tools.test.reporter")
local Context = require("base_tools.test.context")
---@alias BaseTestHook fun(t: BaseTestContext)
---@class BaseTest: BaseTestAssertions, BaseTestAsync
---@field before_all fun(fn: BaseTestHook)
---@field after_all fun(fn: BaseTestHook)
---@field before_each fun(fn: BaseTestHook)
---@field after_each fun(fn: BaseTestHook)
local M = vim.tbl_extend("error", require("base_tools.test.async"), require("base_tools.test.assert"))
local function group(name)
  return { name = name, children = {}, before_each = {}, after_each = {}, before_all = {}, after_all = {} }
end

local current = group("")
local running = false
local skip = {}

---@param name string
---@param fn fun()
function M.describe(name, fn)
  assert(not running, "Cannot register during test.run")
  local parent = current
  current = group(name)
  table.insert(parent.children, current)
  local ok, err = xpcall(fn, debug.traceback)
  current = parent
  if not ok then
    error(err, 0)
  end
end

---@param name string
---@param fn fun(t: BaseTestContext)
function M.it(name, fn)
  assert(not running, "Cannot register during test.run")
  table.insert(current.children, { name = name, fn = assert(fn) })
end

for _, hook in ipairs({ "before_all", "after_all", "before_each", "after_each" }) do
  M[hook] = function(fn)
    assert(not running, "Cannot register during test.run")
    table.insert(current[hook], fn)
  end
end

---@param reason string
function M.skip(reason)
  error({ kind = skip, reason = assert(reason) }, 0)
end

local function traceback(err)
  if type(err) == "table" and err.kind == skip then
    return err
  end
  return debug.traceback(tostring(err), 2)
end

local function execute(root)
  -- Prune groups before running hooks so unselected cases have no side effects.
  local function select_cases(node, path, filter)
    if node.fn then
      return path:find(filter, 1, true) ~= nil
    end
    node.children = vim.tbl_filter(function(child)
      return select_cases(child, path == "" and child.name or path .. " > " .. child.name, filter)
    end, node.children)
    return #node.children > 0
  end

  local counts = { passed = 0, failed = 0, skipped = 0 }
  local function report(status, name, detail)
    counts[status] = counts[status] + 1
    reporter.record(status, name, detail)
    local stream = status == "failed" and io.stderr or io.stdout
    local label = ({ passed = "PASS", failed = "FAIL", skipped = "SKIP" })[status]
    local fd = status == "failed" and 2 or 1
    if (vim.env.NO_COLOR or "") == "" and vim.env.TERM ~= "dumb" and vim.uv.guess_handle(fd) == "tty" then
      local color = ({ passed = 32, failed = 31, skipped = 33 })[status]
      label = ("\27[%dm%s\27[0m"):format(color, label)
    end
    stream:write(label, " ", name, detail and "\n" .. detail or "", "\n")
    stream:flush()
  end

  local function visit(node, path, parents)
    local errors, skipped = {}, nil
    local ctx = Context.new()
    local function call(fn, cleanup)
      if not cleanup and (#errors > 0 or skipped) then
        return
      end
      local ok, err = xpcall(fn, traceback, ctx)
      if not ok then
        if type(err) == "table" and not cleanup and node.fn then
          skipped = tostring(err.reason)
        else
          table.insert(errors, type(err) == "table" and "Invalid skip: " .. tostring(err.reason) or err)
        end
      end
    end
    if node.fn then
      for _, parent in ipairs(parents) do
        for _, fn in ipairs(parent.before_each) do
          call(fn)
        end
      end
      call(node.fn)
      for i = #parents, 1, -1 do
        for _, fn in ipairs(parents[i].after_each) do
          call(fn, true)
        end
      end
    else
      for _, fn in ipairs(node.before_all) do
        call(fn)
      end
      if #errors == 0 then
        table.insert(parents, node)
        for _, child in ipairs(node.children) do
          visit(child, path == "" and child.name or path .. " > " .. child.name, parents)
        end
        table.remove(parents)
      end
      for _, fn in ipairs(node.after_all) do
        call(fn, true)
      end
    end
    ctx:cleanup(call)
    if #errors > 0 then
      report("failed", path == "" and "suite" or path, table.concat(errors, "\n"))
    elseif skipped then
      report("skipped", path, skipped)
    elseif node.fn then
      report("passed", path)
    end
  end
  if not vim.g.base_test_filter or select_cases(root, "", vim.g.base_test_filter) then
    visit(root, "", {})
  end
  return counts
end

---@return { passed: integer, failed: integer, skipped: integer }
function M.run()
  assert(not running, "Nested test.run")
  local root = current
  current = group("")
  running = true
  local ok, counts = xpcall(execute, debug.traceback, root)
  running = false
  if not ok then
    error(counts, 0)
  end
  local summary = ("%d passed, %d failed, %d skipped"):format(counts.passed, counts.failed, counts.skipped)
  if counts.failed > 0 then
    error(summary, 0)
  end
  print(summary)
  return counts
end

return M

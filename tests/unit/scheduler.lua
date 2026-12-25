vim.opt.rtp:prepend(vim.fn.getcwd())
local test = require("base_tools.test")
local scheduler = require("base_tools.scheduler")

local function wait(predicate)
  assert(vim.wait(1000, predicate, 1))
end

test.it("merge requests and throttle a non-recursive follow-up", function()
  local starts, task = {}
  task = scheduler.new({
    interval = 20,
    callback = function()
      assert(not vim.in_fast_event())
      starts[#starts + 1] = vim.uv.hrtime()
      if #starts == 1 then
        task:request()
        task:request()
        test.eq(1, #starts)
        return 5000
      end
    end,
  })
  for _ = 1, 100 do
    task:request()
  end
  test.eq(0, #starts)
  wait(function()
    return #starts >= 2
  end)
  assert(starts[2] - starts[1] >= 20e6)
  vim.wait(40)
  test.eq(2, #starts)
  task:close()
end)

test.it("automatic deadlines bypass request throttling and cancel suppresses rearming", function()
  local task, count, start = nil, 0, nil
  task = scheduler.new({
    interval = 5000,
    callback = function()
      count = count + 1
      if count == 1 then
        start = vim.uv.hrtime()
        return 10
      end
      assert(vim.uv.hrtime() - start >= 10e6)
      task:cancel()
      return 0
    end,
  })
  task:request()
  wait(function()
    return count >= 2
  end)
  vim.wait(20)
  test.eq(2, count)
  task:close()
end)

test.it("cancel, reuse, replace a wake and close with queued work", function()
  local count = 0
  local task = scheduler.new({
    callback = function()
      count = count + 1
      return 5000
    end,
  })
  task:request()
  task:cancel()
  vim.wait(10)
  test.eq(0, count)
  for i = 1, 2 do
    task:request()
    wait(function()
      return count == i
    end)
  end
  task:request()
  task:close()
  task:close()
  task:request()
  vim.wait(10)
  test.eq(2, count)
end)

test.it("delayed requests merge at the earliest allowed deadline", function()
  local task, times = nil, {}
  task = scheduler.new({
    interval = 30,
    callback = function()
      times[#times + 1] = vim.uv.hrtime()
      if #times == 1 then
        task:request(5000)
        task:request(1)
        task:request(5000)
      elseif #times == 2 then
        task:request(45)
        return 1
      end
    end,
  })
  for _, invalid in ipairs({ -1, math.huge, 0 / 0, false, "1" }) do
    assert(not pcall(task.request, task, invalid))
  end
  local start = vim.uv.hrtime()
  task:request(5000)
  task:request(10)
  task:request(5000)
  wait(function()
    return #times >= 3
  end)
  assert(times[1] - start >= 10e6)
  assert(times[2] - times[1] >= 30e6)
  assert(times[3] - times[2] >= 45e6)
  task:close()
end)

test.it("cancel a delay and advance a new one to the next loop", function()
  local calls = 0
  local task = scheduler.new({
    callback = function()
      calls = calls + 1
    end,
  })
  task:request(5)
  task:cancel()
  vim.wait(20)
  test.eq(0, calls)
  task:request(5000)
  task:request()
  test.eq(0, calls)
  wait(function()
    return calls == 1
  end)
  task:request(5)
  task:close()
  vim.wait(20)
  test.eq(1, calls)
end)

test.run()

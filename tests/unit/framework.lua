vim.opt.rtp:prepend(vim.fn.getcwd())
local test = require("base_tools.test")
local log = {}
local function record(s)
  return function()
    table.insert(log, s)
  end
end
test.before_each(record("outer"))
test.after_each(record("done"))
test.describe("nested", function()
  test.before_all(record("start"))
  test.after_all(record("end"))
  test.before_each(record("inner"))
  test.after_each(record("out"))
  test.it("assertions", function()
    test.eq({ 1 }, { 1 })
    test.ne({}, { 1 })
    test.same_ref(log, log)
    test.truthy(0)
    test.falsy(false)
    test.is_nil(nil)
    test.not_nil(false)
    test.type("table", log)
    test.contains("a.b", ".")
    test.matches("abc", "^a")
    test.raises("a.b", function()
      error("a.b")
    end)
    test.raises("Actual:", function()
      test.eq(1, 2)
    end)
    test.raises("identical", function()
      test.same_ref({}, {})
    end)
  end)
  test.it("skip", function()
    test.skip("intentional")
  end)
end)
local counts = test.run()
if not vim.g.base_test_filter then
  assert(counts.passed == 1 and counts.skipped == 1)
  assert(table.concat(log, ",") == "start,outer,inner,out,done,outer,inner,out,done,end")
end
test.it("registry reset", record("reset"))
local reset = test.run()
if not vim.g.base_test_filter then
  assert(reset.passed == 1 and log[#log] == "reset")
end

-- Exercise the process exit contract independently of the assertions under test.
local function failure_probe(source)
  local result = vim
    .system({
      vim.v.progpath,
      "--headless",
      "-u",
      "NONE",
      "-i",
      "NONE",
      "-n",
      "-l",
      "-",
    }, {
      env = { NO_COLOR = "1" },
      stdin = [[vim.opt.rtp:prepend(vim.fn.getcwd())
local test = require("base_tools.test")
]] .. source,
      text = true,
    })
    :wait(5000)
  assert(result.code == 1, vim.inspect(result))
  return result.stdout .. result.stderr
end
local output = failure_probe([[
test.it("broken", function() test.eq("expected", "actual") end)
test.it("later", function() end)
test.run()
]])
assert(output:find("FAIL broken") and output:find("PASS later") and output:find("1 passed, 1 failed"), output)

local dir, buf, win, edited
local cwd, origin, old = vim.fn.getcwd(), vim.api.nvim_get_current_win(), vim.go.ignorecase
local env = vim.env.BASE_TEST_CONTEXT
test.it("owns resources", function(t)
  dir = t:tempdir()
  t:chdir(dir)
  t:set_env("BASE_TEST_CONTEXT", "changed")
  t:set_option("ignorecase", not old)
  buf = t:buf({ "scratch" }, { filetype = "lua" })
  win = t:win()
  local file = t:write_file(dir .. "/a b 中文", { "hello" })
  edited = t:edit(file)
  assert(vim.api.nvim_get_current_line() == "hello")
  assert(vim.fn.filereadable(t:tempfile()) == 1)
  assert(not pcall(t.write_file, t, file, {}))
end)
test.it("releases resources", function()
  assert(not vim.uv.fs_stat(dir) and vim.fn.getcwd() == cwd)
  assert(vim.env.BASE_TEST_CONTEXT == env and vim.go.ignorecase == old)
  assert(not vim.api.nvim_buf_is_valid(buf) and not vim.api.nvim_buf_is_valid(edited))
  assert(not vim.api.nvim_win_is_valid(win) and vim.api.nvim_get_current_win() == origin)
end)
test.run()
output = failure_probe([[
test.it("broken", function(t)
  t:defer(function() print("last cleanup") end)
  t:defer(function() error("cleanup failed") end)
  error("body failed")
end)
test.run()
]])
assert(output:find("body failed") and output:find("cleanup failed") and output:find("last cleanup"), output)

local function original(...)
  return ...
end
local target = { fn = original }
test.it("spies preserve nil arguments and multiple results", function(t)
  local spy = t:spy(target, "fn")
  local a, b, c = target.fn(1, nil, 3, nil)
  assert(a == 1 and b == nil and c == 3 and spy.calls[1].n == 4)
  assert(spy:count() == 1)
  spy:restore()
  assert(target.fn == original)
  t:stub(target, "fn", function()
    return false
  end)
  assert(target.fn() == false)
  t:mock_module("base_tools_test_fake", target)
  assert(require("base_tools_test_fake") == target)
end)
test.it("restores replacements", function()
  assert(target.fn == original and package.loaded.base_tools_test_fake == nil)
end)
test.it("waits and reports the last assertion", function()
  local ready = false
  vim.schedule(function()
    ready = true
  end)
  test.wait(function()
    return ready
  end)
  vim.schedule(function()
    ready = false
  end)
  test.eventually(function()
    test.eq(false, ready)
  end)
  test.raises("Actual:", function()
    test.eventually(function()
      test.eq(1, 2)
    end, { timeout = 10, interval = 1 })
  end)
  test.raises("deadline", function()
    test.wait(function()
      return false
    end, { timeout = 10, message = "deadline" })
  end)
end)
test.run()

local sequence = {}
test.describe("hook contexts", function()
  local suite
  test.before_all(function(t)
    suite = t
    t:defer(function()
      table.insert(sequence, "group")
    end)
  end)
  test.before_each(function(t)
    assert(t ~= suite)
    t:defer(function()
      table.insert(sequence, "first")
    end)
    t:defer(function()
      table.insert(sequence, "second")
    end)
  end)
  test.it("cleans up skipped cases", function()
    test.skip("exercise cleanup")
  end)
  test.after_all(function(t)
    assert(t == suite)
    assert(table.concat(sequence, ",") == "second,first")
  end)
end)
test.run()
if not vim.g.base_test_filter then
  assert(table.concat(sequence, ",") == "second,first,group")
end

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
assert(counts.passed == 1 and counts.skipped == 1)
assert(table.concat(log, ",") == "start,outer,inner,out,done,outer,inner,out,done,end")
test.it("registry reset", record("reset"))
assert(test.run().passed == 1 and log[#log] == "reset")

-- Exercise the process exit contract independently of the assertions under test.
local function failure_probe(source)
  local result = vim
    .system(
      {
        vim.v.progpath,
        "--headless",
        "-u",
        "NONE",
        "-i",
        "NONE",
        "-n",
        "-l",
        "-",
      },
      {
        stdin = [[vim.opt.rtp:prepend(vim.fn.getcwd())
local test = require("base_tools.test")
]] .. source,
        text = true,
      }
    )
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

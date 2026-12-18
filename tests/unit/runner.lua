local test = require("base_tools.test")
local runner = require("base_tools.test.runner")
local fixtures = require("base_tools.test.fixtures")
local process = require("base_tools.test.process")
local base = vim.fn.getcwd()
local function project(t)
  local root = t:tempdir()
  vim.fn.mkdir(root .. "/tests/unit", "p")
  return { root = root, paths = { base } }
end

local function add(config, name, body)
  local file = config.root .. "/tests/unit/" .. name .. ".lua"
  assert(vim.fn.writefile({ "local test=require('base_tools.test')", body:gsub("\n", " "), "test.run()" }, file) == 0)
end

test.it("discovers files and filters nested cases before running hooks", function(t)
  local config = project(t)
  t:stub(_G, "print")
  add(
    config,
    "one",
    [[test.describe("nested",function() test.it("chosen",function() end) end)
test.describe("unselected",function() test.before_all(function() error("bad") end) test.it("other",function() end) end)]]
  )
  test.raises("No such", function()
    runner.discover(config, "unit/missing")
  end)
  test.eq("unit/one", runner.discover(config, "all")[1].name)
  local output = config.root .. "/out"
  local report = runner.run(config, { "unit/one", "--filter", "nested > chosen", "--output", output })
  test.eq(1, report.tests.passed)
  test.eq("nested > chosen", report.files[1].tests[1].name)
  test.raises("overwrite", function()
    runner.run(config, { "--output", output })
  end)
  test.raises("Test run failed", function()
    runner.run(config, { "--filter", "unknown", "--output", config.root .. "/none" })
  end)
end)

test.it("isolates editor state and continues after missing dependencies and failures", function(t)
  local config = project(t)
  t:stub(_G, "print")
  config.requires = { ["unit/a"] = { "absent.nvim" } }
  add(config, "a", "error('must not execute')")
  add(
    config,
    "b",
    [[test.it("fails",function() vim.fn.writefile({"x"},vim.env.XDG_STATE_HOME.."/probe"); error("expected failure") end)]]
  )
  add(
    config,
    "c",
    [[test.it("runs",function() assert(not vim.env.NVIM and vim.fn.filereadable(vim.env.XDG_STATE_HOME.."/probe")==0) end)]]
  )
  local out = config.root .. "/result"
  test.raises("Test run failed", function()
    runner.run(config, { "all", "--output", out })
  end)
  local summary = vim.json.decode(vim.fn.readfile(out .. "/summary.json")[1])
  test.eq(2, summary.failed)
  test.eq("passed", summary.files[3].status)
  test.contains(vim.fn.readfile(out .. "/unit/a/output.log")[1], "Undeclared fixture")
end)

test.it("stops detached grandchildren on timeout", function(t)
  local file = t:tempfile({
    [[local child=vim.system({vim.v.progpath,"-u","NONE","-i","NONE","--headless","-c","sleep 20","-c","qa!"},{detach=true})]],
    [[vim.fn.writefile({tostring(child.pid)},arg[1])]],
    [[vim.wait(20000)]],
  })
  local pidfile = t:tempfile()
  local result = process.run({ vim.v.progpath, "-l", file, pidfile }, {}, 1000)
  local pid = assert(tonumber(vim.fn.readfile(pidfile)[1]))
  t:defer(function()
    if vim.uv.kill(pid, 0) then
      vim.uv.kill(pid, 9)
    end
  end)
  test.eq(124, result.code)
  test.wait(function()
    return not vim.uv.kill(pid, 0)
  end, { timeout = 2000 })
end)

test.it("installs explicitly from a local Git mirror and never overwrites an existing fixture", function(t)
  local config = project(t)
  t:stub(_G, "print")
  local repo = t:tempdir()
  local function git(...)
    local result = vim.system({ "git", "-C", repo, ... }, { text = true }):wait()
    assert(result.code == 0, result.stderr)
    return vim.trim(result.stdout)
  end
  git("init", "-q")
  vim.fn.writefile({ "fixture" }, repo .. "/example")
  git("add", "example")
  git(
    "-c",
    "user.name=Test",
    "-c",
    "user.email=test@example.org",
    "-c",
    "commit.gpgsign=false",
    "commit",
    "-qm",
    "fixture"
  )
  local spec = { path = config.root .. "/fixture", repository = "local/fixture", revision = git("rev-parse", "HEAD") }
  config.fixtures = { fixture = spec }
  t:set_env("GIT_ALLOW_PROTOCOL", "file")
  t:set_env("GIT_CONFIG_COUNT", "1")
  t:set_env("GIT_CONFIG_KEY_0", "url.file://" .. repo .. ".insteadOf")
  t:set_env("GIT_CONFIG_VALUE_0", "https://github.com/local/fixture.git")
  test.raises("mismatched", function()
    fixtures.resolve(config, true)
  end)
  fixtures.resolve(config, true, true)
  test.eq(spec.revision, fixtures.resolve(config, true).fixture.revision)
  vim.fn.writefile({ "local" }, spec.path .. "/example")
  test.raises("mismatched", function()
    fixtures.resolve(config, true, true)
  end)
  test.eq("local", vim.fn.readfile(spec.path .. "/example")[1])
  spec.path = config.root .. "/tests"
  test.raises("mismatched", function()
    fixtures.resolve(config, true, true)
  end)
end)
test.run()

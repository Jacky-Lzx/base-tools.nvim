local test = require("base_tools.test")
local reporter = require("base_tools.test.reporter")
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
  t:stub(reporter, "line")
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
  t:stub(reporter, "line")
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

local function mirror(t)
  t:stub(_G, "print")
  t:stub(reporter, "line")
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
  t:set_env("GIT_ALLOW_PROTOCOL", "file")
  t:set_env("GIT_CONFIG_COUNT", "1")
  t:set_env("GIT_CONFIG_KEY_0", "url.file://" .. repo .. ".insteadOf")
  t:set_env("GIT_CONFIG_VALUE_0", "https://github.com/local/fixture.git")
  return repo, git
end

test.it("installs explicitly from a local Git mirror and never overwrites an existing fixture", function(t)
  local config = project(t)
  local _, git = mirror(t)
  local spec = { path = config.root .. "/fixture", repository = "local/fixture", revision = git("rev-parse", "HEAD") }
  config.fixtures = { fixture = spec }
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

test.it("fetches a moving default branch in isolation and reproduces an explicit SHA", function(t)
  local config = project(t)
  config.paths = nil
  assert(vim.uv.fs_symlink(base .. "/lua", config.root .. "/lua", { dir = true }))
  local repo, git = mirror(t)
  git("branch", "-m", "release-test")
  local function publish(value)
    vim.fn.mkdir(repo .. "/lua", "p")
    vim.fn.writefile({ "return " .. vim.inspect(value) }, repo .. "/lua/example.lua")
    git("add", "lua")
    git(
      "-c",
      "user.name=Test",
      "-c",
      "user.email=test@example.org",
      "-c",
      "commit.gpgsign=false",
      "commit",
      "-qm",
      value
    )
    return git("rev-parse", "HEAD")
  end
  local first = publish("first")
  config.fixtures = { example = "local/fixture" }
  config.dependencies = { "example" }
  t:set_env("BASE_TOOLS_PATH", "ignored")
  local function run(name, value, keep)
    add(config, "version", [[test.it("loads the resolved checkout",function()
      assert(not vim.env.BASE_TOOLS_PATH)
      assert(require("example")=="]] .. value .. [[")
    end)]])
    local args = { "all", "--remote", "--output", config.root .. "/" .. name }
    if keep then
      table.insert(args, "--keep")
    end
    local report = runner.run(config, args)
    test.eq("remote", report.mode)
    return report.fixtures.example
  end
  local initial = run("initial", "first")
  test.eq(first, initial.revision)
  test.is_nil(vim.uv.fs_stat(initial.path))
  local second = publish("second")
  local override = t:tempdir()
  vim.fn.writefile({ "untouched" }, override .. "/local")
  config.fixtures.example = { repository = "local/fixture", path = override }
  local latest = run("latest", "second", true)
  test.eq(second, latest.revision)
  test.truthy(vim.uv.fs_stat(latest.path))
  config.fixtures.example.revision = first
  test.eq(first, run("pinned", "first").revision)
  test.raises("Test run failed", function()
    run("failed", "wrong")
  end)
  test.truthy(vim.uv.fs_stat(config.root .. "/failed/fixtures/example/.git"))
  test.eq({ "local" }, vim.fn.readdir(override))
  test.raises("cannot be combined", function()
    runner.run(config, { "--remote", "--locked" })
  end)
end)

test.it("colors runner output without changing saved results", function(t)
  local config = project(t)
  local out = config.root .. "/out"
  t:set_env("GITHUB_ACTIONS", "true")
  t:set_env("TERM", "xterm")
  t:set_env("NO_COLOR", nil)
  local console = {}
  t:stub(reporter, "line", function(line)
    table.insert(console, line)
  end)
  add(
    config,
    "colors",
    [[
    test.it("ok",function() end)
    test.it("later",function() test.skip("unavailable") end)
    test.it("broken",function() error("failure detail") end)
  ]]
  )
  test.raises("Test run failed", function()
    runner.run(config, { "all", "--output", out })
  end)
  local text = table.concat(console, "\n")
  for _, token in ipairs({ "36m[1/1]", "32mPASS", "33mSKIP", "31mFAIL", "31m1 failed" }) do
    test.contains(text, "\27[1;" .. token .. "\27[0m")
  end
  for _, path in ipairs({ "summary.json", "unit/colors/output.log", "unit/colors/cases.jsonl" }) do
    local data = table.concat(vim.fn.readfile(out .. "/" .. path), "\n")
    test.eq(nil, data:find("\27", 1, true))
    test.eq(nil, data:find("\\u001b", 1, true))
  end
end)

test.it("respects terminal capabilities and NO_COLOR", function(t)
  local text = "PASS case\n1 passed, 0 failed, 0 skipped"
  local indented = "  PASS case\n  1 passed, 0 failed, 0 skipped"
  t:set_env("GITHUB_ACTIONS", nil)
  t:set_env("NO_COLOR", nil)
  t:set_env("TERM", "xterm")
  t:stub(vim.uv, "guess_handle", function()
    return "pipe"
  end)
  test.eq(indented, reporter.output(text))
  t:stub(vim.uv, "guess_handle", function()
    return "tty"
  end)
  test.contains(reporter.output(text), "  \27[1;32mPASS\27[0m")
  t:set_env("TERM", "dumb")
  test.eq(indented, reporter.output(text))
  t:set_env("TERM", "xterm")
  t:set_env("NO_COLOR", "1")
  test.eq(indented, reporter.output(text))
end)

test.it("emits real ANSI bytes in GitHub Actions and plain text in local pipes", function(t)
  local config = project(t)
  add(config, "example", [[test.it("example",function() end)]])
  local script = t:tempfile({
    "vim.opt.rtp:prepend(vim.fn.getcwd())",
    "require('base_tools.test.runner').run({root=arg[1], paths={vim.fn.getcwd()}}, {})",
  })
  local function run(actions, no_color)
    local result = vim
      .system({ vim.v.progpath, "-l", script, config.root }, {
        env = { GITHUB_ACTIONS = actions, NO_COLOR = no_color, TERM = "xterm" },
      })
      :wait(10000)
    assert(result.code == 0, result.stderr)
    return result.stdout
  end
  local colored = run("true", "")
  test.contains(colored, "  \27[1;32mPASS\27[0m example")
  test.eq(nil, colored:find("^[[", 1, true))
  local plain = colored:gsub("\27%[[%d;]+m", "")
  test.eq(plain, run("false", ""))
  test.eq(plain, run("true", "1"))
end)

test.run()

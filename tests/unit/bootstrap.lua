local test = require("base_tools.test")
local bootstrap = require("base_tools.test.bootstrap")

test.it("validates remote arguments before downloading dependencies", function()
  local opts = bootstrap.options({ "--remote", "--filter", "fixtures", "unit" })
  test.eq("unit", opts.target)
  test.eq("fixtures", opts.filter)
  test.raises("cannot be combined", function()
    bootstrap.options({ "fixtures", "--remote" })
  end)
  test.raises("Missing value", function()
    bootstrap.options({ "--output", "--remote" })
  end)
end)

local base = vim.fn.getcwd()

test.it("includes opt-in suites only by exact selection or syntax check", function()
  local suites = { "unit", "tui" }
  local explicit = { "acceptance", "acceptance-tools" }
  local function selected(args)
    return bootstrap.selected_suites(suites, explicit, bootstrap.options(args))
  end
  test.eq(suites, selected({}))
  test.eq(suites, selected({ "all" }))
  test.eq({ "unit", "tui", "acceptance-tools" }, selected({ "unit,acceptance-tools/clean" }))
  test.eq({ "unit", "tui", "acceptance" }, selected({ "acceptance" }))
  test.eq({ "unit", "tui", "acceptance", "acceptance-tools" }, selected({ "--check" }))
  test.eq({ "unit", "tui" }, suites)
end)

local function run(args, env)
  local cmd = { vim.v.progpath, "-l" }
  local result = vim.system(vim.list_extend(cmd, args), { env = env, text = true }):wait(15000)
  return result.code, result.stdout .. result.stderr
end

local function plugin(t)
  local root = t:tempdir() .. "/plugin"
  vim.fn.mkdir(root .. "/tests/unit", "p")
  local update = { base .. "/scripts/update-bootstrap.lua", root }
  local code, message = run(update)
  assert(code == 0, message)
  vim.fn.writefile({ [[dofile(vim.fs.dirname(arg[0]) .. "/bootstrap.lua").run()]] }, root .. "/tests/run.lua")
  vim.fn.writefile({
    [[local test = require("base_tools.test")]],
    [[test.it("runs", function() end)]],
    [[test.run()]],
  }, root .. "/tests/unit/example.lua")
  return root, update
end

test.it("updates generated copies only and supports a local runner from another directory", function(t)
  local root, update = plugin(t)
  local file = root .. "/tests/bootstrap.lua"
  local _, message = run(update)
  test.contains(message, "Up to date")
  vim.fn.writefile({ "stale" }, file, "a")
  test.eq(0, run(update))
  local code, output = run({ root .. "/tests/run.lua", "all" }, { BASE_TOOLS_PATH = base })
  assert(code == 0, output)
  test.contains(output, "1 passed")
  vim.fn.writefile({ "custom" }, file)
  test.eq(1, run(update))
  test.eq({ "custom" }, vim.fn.readfile(file))
end)

test.it("bootstraps an isolated runner, respects pins and retains failure evidence", function(t)
  local root = plugin(t)
  local repo = t:tempdir()
  local function git(...)
    local args =
      { "git", "-C", repo, "-c", "user.name=Test", "-c", "user.email=test@example.org", "-c", "commit.gpgsign=false" }
    local result = vim.system(vim.list_extend(args, { ... }), { text = true }):wait()
    assert(result.code == 0, result.stderr)
    return vim.trim(result.stdout)
  end
  git("init", "-q")
  -- Use the working sources, including uncommitted edits, without network access.
  for file, kind in vim.fs.dir("lua/base_tools/test", { depth = math.huge }) do
    if kind == "file" then
      local path = "lua/base_tools/test/" .. file
      vim.fn.mkdir(vim.fs.dirname(repo .. "/" .. path), "p")
      assert(vim.uv.fs_copyfile(path, repo .. "/" .. path))
    end
  end
  git("add", "lua")
  git("commit", "-qm", "runner")
  local sha = git("rev-parse", "HEAD")
  git("commit", "--allow-empty", "-qm", "newer")
  local env = {
    GIT_ALLOW_PROTOCOL = "file",
    GIT_CONFIG_COUNT = "1",
    GIT_CONFIG_KEY_0 = "url.file://" .. repo .. ".insteadOf",
    GIT_CONFIG_VALUE_0 = "https://github.com/Jacky-Lzx/base-tools.nvim.git",
    BASE_TOOLS_PATH = root .. "/missing",
    TMPDIR = t:tempdir(),
  }
  local script = root .. "/tests/run.lua"
  local function remote(label, flag)
    local out = root .. "/" .. label
    local code, output = run({ script, "all", "--remote", "--output", out, flag }, env)
    assert(code == (label == "failed" and 1 or 0), output)
    return vim.json.decode(vim.fn.readfile(out .. "/summary.json")[1]).fixtures["base-tools.nvim"]
  end
  local latest = remote("latest")
  test.eq(git("rev-parse", "HEAD"), latest.revision)
  test.is_nil(vim.uv.fs_stat(latest.path))
  vim.fn.writefile({
    [[local test = dofile(vim.fs.dirname(arg[0]) .. "/bootstrap.lua")]],
    ([[test.run({fixtures={["base-tools.nvim"]={repository="Jacky-Lzx/base-tools.nvim",revision="%s"}}})]]):format(sha),
  }, script)
  local pinned = remote("pinned", "--keep")
  test.eq(sha, pinned.revision)
  test.truthy(vim.uv.fs_stat(pinned.path))
  vim.fn.writefile({ [[error("intentional failure")]] }, root .. "/tests/unit/example.lua")
  test.truthy(vim.uv.fs_stat(remote("failed").path))
  test.is_nil(vim.uv.fs_stat(env.BASE_TOOLS_PATH))
  env.BASE_TOOLS_PATH = nil
  test.eq(0, run({ script, "fixtures" }, env))
  test.eq(sha, bootstrap.inspect(vim.fs.dirname(root) .. "/base-tools.nvim").revision)
end)

test.run()

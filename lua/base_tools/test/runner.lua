local fixtures = require("base_tools.test.fixtures")
local environment = require("base_tools.test.environment")
local process = require("base_tools.test.process")
local M = {}

-- Run a file in a fresh editor without sourcing the user's configuration.
function M.execute(root, case, dir, paths)
  local env = environment.create(dir, paths)
  env.BASE_TEST_FILTER = case.filter
  env.BASE_TEST_RESULTS = dir .. "/cases.jsonl"
  local argv = {
    env.NVIM_BIN,
    "--headless",
    "-u",
    "NONE",
    "-i",
    "NONE",
    "--noplugin",
    "-n",
    "--cmd",
    "lua for _,p in ipairs(vim.json.decode(vim.env.BASE_TEST_PATHS)) do vim.opt.rtp:prepend(p) end",
    "--cmd",
    "lua vim.g.base_test_filter=vim.env.BASE_TEST_FILTER; vim.g.base_test_results=vim.env.BASE_TEST_RESULTS",
    "-l",
    case.file,
  }
  local result = process.run(argv, { cwd = root, env = env, clear_env = true }, case.timeout or 90000)
  local output = (result.stdout or "") .. (result.stderr or "")
  assert(vim.fn.writefile(vim.split(output, "\n"), dir .. "/output.log", "b") == 0)
  return result.code == 0 and result.signal == 0, output
end

local reporter = require("base_tools.test.reporter")
local function options(args)
  local opts = {}
  local i = 1
  while i <= #args do
    local key = args[i]
    if key == "--list" or key == "--check" or key == "--keep" or key == "--locked" or key == "--remote" then
      opts[key:sub(3)] = true
    elseif key == "--filter" or key == "--output" then
      i = i + 1
      assert(args[i] and args[i] ~= "" and not args[i]:match("^%-%-"), "Missing value for " .. key)
      opts[key:sub(3)] = args[i]
    else
      assert(not key:match("^%-") and not opts.target, "Unexpected argument: " .. key)
      opts.target = key
    end
    i = i + 1
  end
  return opts
end

function M.discover(config, target)
  local selected = {}
  local suites = config.suites or { "unit", "integration", "tui", "bench" }
  local tests = config.root .. "/tests/"
  local filters = target and target ~= "default" and vim.split(target, ",", { plain = true })
    or (config.default or { "unit", "tui" })
  local matched = {}
  for _, suite in ipairs(suites) do
    local dir = tests .. suite
    if vim.fn.isdirectory(dir) == 1 then
      for file, kind in vim.fs.dir(dir, { depth = math.huge }) do
        if kind == "file" and file:match("%.lua$") then
          local name = suite .. "/" .. file:sub(1, -5)
          for _, key in ipairs(filters) do
            if key == suite or key == name or (key == "all" and suite ~= "bench") then
              matched[key] = true
              selected[name] = {
                name = name,
                file = dir .. "/" .. file,
                timeout = (config.timeouts or {})[name] or config.timeout,
              }
            end
          end
        end
      end
    end
  end
  if target and target ~= "default" then
    for _, key in ipairs(filters) do
      assert(matched[key], "No such suite or file: " .. key)
    end
  end
  local list = vim.tbl_values(selected)
  table.sort(list, function(a, b)
    return a.name < b.name
  end)
  assert(#list > 0, "No tests discovered")
  return list
end

local function output_directory(path)
  if not path then
    return assert(vim.uv.fs_mkdtemp(vim.uv.os_tmpdir() .. "/nvim-tests-XXXXXX"))
  end
  path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  assert(vim.uv.fs_mkdir(path, 448), "Refusing to overwrite " .. path)
  return path
end

function M.run(config, args)
  local opts = options(args or arg)
  assert(
    not opts.remote or (not opts.locked and opts.target ~= "fixtures"),
    "--remote cannot be combined with --locked or fixtures"
  )
  config.root = assert(vim.uv.fs_realpath(config.root))
  if opts.target == "fixtures" then
    return fixtures.resolve(config, true, true)
  end
  local list = M.discover(config, opts.check and "all" or opts.target)
  if opts.list or opts.check then
    for _, case in ipairs(list) do
      if opts.check then
        assert(loadfile(case.file))
      end
      print(case.name)
    end
    return
  end
  local out = output_directory(opts.output)
  local remote
  if opts.remote then
    assert(not config.paths or #config.paths == 0, "Use dependencies instead of local paths with --remote")
    remote = config.remote_dir or (out .. "/fixtures")
    if not config.remote_dir then
      assert(vim.uv.fs_mkdir(remote, 448))
    end
  end
  local ok, records = pcall(fixtures.resolve, config, opts.locked, false, remote)
  if not ok then
    vim.fn.writefile({ tostring(records) }, out .. "/fixtures.log")
    error(tostring(records) .. "\nArtifacts: " .. out, 0)
  end
  local summary =
    { directory = out, files = {}, passed = 0, failed = 0, tests = { passed = 0, failed = 0, skipped = 0 } }
  summary.fixtures = records
  summary.mode = opts.remote and "remote" or "local"
  local matches = 0
  for i, case in ipairs(list) do
    local dir = out .. "/" .. case.name
    local start = vim.uv.hrtime()
    if opts.filter and not case.name:find(opts.filter, 1, true) then
      case.filter = opts.filter
    end
    reporter.line(reporter.style("heading", ("[%d/%d]"):format(i, #list)) .. " " .. reporter.style("bold", case.name))
    local ok, passed, output = pcall(function()
      return M.execute(config.root, case, dir, fixtures.paths(config, records, case.name))
    end)
    if not ok then
      output = tostring(passed)
      passed = false
      vim.fn.mkdir(dir, "p")
      vim.fn.writefile({ output }, dir .. "/output.log")
    end
    local cases = reporter.read(dir)
    if passed and not case.filter and #cases == 0 then
      passed = false
      output = output .. "\nNo tests reported. Did the file call test.run()?"
      vim.fn.writefile(vim.split(output, "\n"), dir .. "/output.log", "b")
    end
    for _, entry in ipairs(cases) do
      summary.tests[entry.status] = summary.tests[entry.status] + 1
      if entry.status == "failed" then
        passed = false
      end
    end
    local status = passed and "passed" or "failed"
    if passed and case.filter and #cases == 0 then
      status = "filtered"
    else
      matches = matches + 1
      summary[status] = summary[status] + 1
      reporter.line(reporter.output(vim.trim(output)))
    end
    table.insert(
      summary.files,
      { name = case.name, status = status, tests = cases, seconds = (vim.uv.hrtime() - start) / 1e9 }
    )
  end
  if matches == 0 then
    summary.failed = summary.failed + 1
    reporter.line(reporter.style("FAIL", "No test matched:") .. " " .. opts.filter)
  end
  if remote and not config.remote_dir and not opts.keep and summary.failed == 0 then
    vim.fn.delete(remote, "rf")
  end
  return reporter.finish(summary, opts.keep or opts.output)
end
return M

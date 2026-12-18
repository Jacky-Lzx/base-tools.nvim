local environment = require("base_tools.test.environment")
local process = require("base_tools.test.process")
local M = {}

-- Run a file in a fresh editor without sourcing the user's configuration.
function M.execute(root, case, dir, paths)
  local env = environment.create(dir, paths)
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
    "-l",
    case.file,
  }
  local result = process.run(argv, { cwd = root, env = env, clear_env = true }, case.timeout or 90000)
  local output = (result.stdout or "") .. (result.stderr or "")
  assert(vim.fn.writefile(vim.split(output, "\n"), dir .. "/output.log", "b") == 0)
  return result.code == 0 and result.signal == 0, output
end
return M

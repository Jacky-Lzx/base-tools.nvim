local M = {}

function M.create(dir, paths)
  local env = vim.fn.environ()
  for _, key in ipairs({
    "NVIM",
    "NVIM_LISTEN_ADDRESS",
    "NVIM_APPNAME",
    "BASE_TOOLS_PATH",
    "VIMINIT",
    "EXINIT",
    "LUA_INIT",
    "LUA_PATH",
    "LUA_CPATH",
    "VIMRUNTIME",
    "VIM",
  }) do
    env[key] = nil
  end
  for _, name in ipairs({ "data", "state", "cache", "config", "runtime", "tmp" }) do
    local path = dir .. "/" .. name
    vim.fn.mkdir(path, "p", 448)
    local key = name == "tmp" and "TMPDIR"
      or name == "runtime" and "XDG_RUNTIME_DIR"
      or "XDG_" .. name:upper() .. "_HOME"
    env[key] = path
  end
  env.NVIM_LOG_FILE = dir .. "/nvim.log"
  env.NVIM_TEST_TMP = dir
  env.BASE_TEST_PATHS = vim.json.encode(paths)
  env.NVIM_BIN = vim.fn.exepath(env.NVIM_BIN or vim.v.progpath)
  assert(env.NVIM_BIN ~= "", "Cannot resolve NVIM_BIN")
  return env
end

return M

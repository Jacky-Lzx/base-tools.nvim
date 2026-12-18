-- Standalone entry point, also distributed to plugin test suites.
local M = {}

function M.options(args)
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
  assert(
    not opts.remote or (not opts.locked and opts.target ~= "fixtures"),
    "--remote cannot be combined with --locked or fixtures"
  )
  return opts
end

local function git(path, ...)
  local result = vim
    .system({ "git", "-C", path, ... }, { text = true, env = { GIT_TERMINAL_PROMPT = "0" } })
    :wait(60000)
  assert(result.code == 0, result.stderr)
  return vim.trim(result.stdout)
end

function M.inspect(path)
  if not vim.uv.fs_stat(path .. "/.git") then
    return { path = path }
  end
  return { path = path, revision = git(path, "rev-parse", "HEAD"), dirty = git(path, "status", "--porcelain") ~= "" }
end

function M.install(path, spec, required)
  assert(not vim.uv.fs_lstat(path), "Refusing to replace " .. path)
  local stage = assert(vim.uv.fs_mkdtemp(path .. ".tmp-XXXXXX"))
  local ok, err = pcall(function()
    git(stage, "init", "-q")
    -- Fetch HEAD directly so a moving branch is resolved exactly once.
    git(stage, "fetch", "--depth=1", "https://github.com/" .. spec.repository .. ".git", spec.revision or "HEAD")
    git(stage, "checkout", "--detach", "FETCH_HEAD")
    local state = M.inspect(stage)
    assert((not spec.revision or state.revision == spec.revision) and not state.dirty, "Unexpected checkout")
    if required then
      assert(
        vim.uv.fs_stat(stage .. "/" .. required),
        spec.repository .. " " .. state.revision .. " lacks " .. required
      )
    end
    assert(not vim.uv.fs_lstat(path), "Fixture appeared during installation")
    assert(vim.uv.fs_rename(stage, path))
  end)
  if not ok then
    vim.fn.delete(stage, "rf")
    error(err, 0)
  end
end

function M.normalize(name, value)
  local spec = type(value) == "string" and { repository = value } or value
  assert(
    name:match("^[%w_-][%w_.-]*$")
      and type(spec) == "table"
      and type(spec.repository) == "string"
      and spec.repository:match("^[%w_.-]+/[%w_.-]+$")
      and (
        not spec.revision or (type(spec.revision) == "string" and #spec.revision == 40 and spec.revision:match("^%x+$"))
      ),
    "Invalid fixture " .. name
  )
  return spec
end

function M.path(root, name, spec, remote)
  if remote then
    return remote .. "/" .. name
  end
  local path = vim.fs.normalize(spec.path or vim.fs.dirname(root) .. "/" .. name)
  return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

return M

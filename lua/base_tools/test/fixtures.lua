local M = {}
local function git(path, ...)
  local result = vim
    .system({ "git", "-C", path, ... }, { text = true, env = { GIT_TERMINAL_PROMPT = "0" } })
    :wait(60000)
  assert(result.code == 0, result.stderr)
  return vim.trim(result.stdout)
end

local function inspect(path)
  if not vim.uv.fs_stat(path .. "/.git") then
    return { path = path }
  end
  return { path = path, revision = git(path, "rev-parse", "HEAD"), dirty = git(path, "status", "--porcelain") ~= "" }
end

local function install(path, spec)
  assert(not vim.uv.fs_lstat(path), "Refusing to replace " .. path)
  local stage = assert(vim.uv.fs_mkdtemp(path .. ".tmp-XXXXXX"))
  local ok, err = pcall(function()
    git(stage, "init", "-q")
    -- Fetch HEAD directly so a moving branch is resolved exactly once.
    git(stage, "fetch", "--depth=1", "https://github.com/" .. spec.repository .. ".git", spec.revision or "HEAD")
    git(stage, "checkout", "--detach", "FETCH_HEAD")
    local state = inspect(stage)
    assert((not spec.revision or state.revision == spec.revision) and not state.dirty, "Unexpected checkout")
    assert(not vim.uv.fs_lstat(path), "Fixture appeared during installation")
    assert(vim.uv.fs_rename(stage, path))
  end)
  if not ok then
    vim.fn.delete(stage, "rf")
    error(err, 0)
  end
end

local function normalize(name, value)
  local spec = type(value) == "string" and { repository = value } or value
  assert(
    name:match("^[%w_-][%w_.-]*$")
      and spec.repository:match("^[%w_.-]+/[%w_.-]+$")
      and (not spec.revision or (#spec.revision == 40 and spec.revision:match("^%x+$"))),
    "Invalid fixture " .. name
  )
  return spec
end

function M.resolve(config, locked, fetch, remote)
  local records = {}
  for _, name in ipairs(vim.fn.sort(vim.tbl_keys(config.fixtures or {}))) do
    local spec = normalize(name, config.fixtures[name])
    if locked and not fetch then
      assert(spec.revision, "--locked requires a full revision for " .. name)
    end
    local path
    if remote then
      path = remote .. "/" .. name
    else
      path = vim.fs.normalize(spec.path or vim.fs.dirname(config.root) .. "/" .. name)
      path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
    end
    if (remote or fetch) and not vim.uv.fs_lstat(path) then
      install(path, spec)
    end
    local info = inspect(path)
    info.expected = spec.revision
    info.repository = spec.repository
    if locked or fetch or remote then
      assert(
        info.revision and not info.dirty and (not spec.revision or info.revision == spec.revision),
        "Missing, dirty or mismatched fixture: " .. path
      )
    end
    records[name] = info
    print(("  %s  %s%s"):format(name, info.revision or "unversioned or absent", info.dirty and " (modified)" or ""))
  end
  return records
end

function M.paths(config, records, name)
  local paths = vim.list_extend({}, config.paths or {})
  local function add(dep, optional)
    local record = assert(records[dep], "Undeclared fixture " .. dep)
    if optional and not vim.uv.fs_stat(record.path) then
      return
    end
    assert(vim.fn.isdirectory(record.path .. "/lua") == 1, "Missing fixture " .. record.path)
    table.insert(paths, record.path)
  end
  for _, dep in ipairs(config.dependencies or {}) do
    add(dep)
  end
  for _, dep in ipairs((config.requires or {})[name] or {}) do
    add(dep)
  end
  for _, dep in ipairs((config.optional or {})[name] or {}) do
    add(dep, true)
  end
  table.insert(paths, config.root)
  return paths
end
return M

local M = {}
local function git(path, ...)
  local result = vim.system({ "git", "-C", path, ... }, { text = true }):wait(60000)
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
    git(stage, "fetch", "--depth=1", "https://github.com/" .. spec.repository .. ".git", spec.revision)
    git(stage, "checkout", "--detach", spec.revision)
    local state = inspect(stage)
    assert(state.revision == spec.revision and not state.dirty, "Unexpected checkout")
    assert(not vim.uv.fs_lstat(path), "Fixture appeared during installation")
    assert(vim.uv.fs_rename(stage, path))
  end)
  if not ok then
    vim.fn.delete(stage, "rf")
    error(err, 0)
  end
end

function M.resolve(config, locked, fetch)
  local records = {}
  for name, spec in pairs(config.fixtures or {}) do
    assert(
      name:match("^[%w_-][%w_.-]*$")
        and spec.repository:match("^[%w_.-]+/[%w_.-]+$")
        and #spec.revision == 40
        and spec.revision:match("^%x+$"),
      "Invalid fixture " .. name
    )
    local path = vim.fs.normalize(spec.path or vim.fs.dirname(config.root) .. "/" .. name)
    path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
    if fetch and not vim.uv.fs_lstat(path) then
      install(path, spec)
    end
    local info = inspect(path)
    info.expected = spec.revision
    if locked or fetch then
      assert(info.revision == spec.revision and not info.dirty, "Missing, dirty or mismatched fixture: " .. path)
    end
    records[name] = info
  end
  return records
end

function M.paths(config, records, name)
  local paths = vim.list_extend({}, config.paths or {})
  for _, dep in ipairs((config.requires or {})[name] or {}) do
    local record = assert(records[dep], "Undeclared fixture " .. dep)
    assert(vim.fn.isdirectory(record.path .. "/lua") == 1, "Missing fixture " .. record.path)
    table.insert(paths, record.path)
  end
  table.insert(paths, config.root)
  return paths
end
return M

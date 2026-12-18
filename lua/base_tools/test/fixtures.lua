local bootstrap = require("base_tools.test.bootstrap")
local M = {}

function M.resolve(config, locked, fetch, remote)
  local records = {}
  for _, name in ipairs(vim.fn.sort(vim.tbl_keys(config.fixtures or {}))) do
    local spec = bootstrap.normalize(name, config.fixtures[name])
    if locked and not fetch then
      assert(spec.revision, "--locked requires a full revision for " .. name)
    end
    local path = bootstrap.path(config.root, name, spec, remote)
    if (remote or fetch) and not vim.uv.fs_lstat(path) then
      bootstrap.install(path, spec)
    end
    local info = bootstrap.inspect(path)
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

local M = {}

local function read_version(module)
  local name = module .. ".version"
  if package.loaded[name] then
    return package.loaded[name]
  end

  local path = vim.api.nvim_get_runtime_file("lua/" .. name:gsub("%.", "/") .. ".lua", false)[1]
    or package.searchpath(name, package.path)
  if not path then
    return nil, "version metadata is unavailable"
  end

  local ok, version = pcall(dofile, path)
  if not ok then
    return nil, "could not load version metadata: " .. tostring(version)
  end
  return version
end

---Check version metadata without activating the dependency through a module loader.
---The dependency provides a `<module>.version` Lua file that returns a version string.
---@param module string Plugin module name
---@param required string Range supported by vim.version.range()
---@return string? version Installed version when compatible
---@return string? err Diagnostic when the version cannot be verified
function M.check(module, required)
  local range = vim.version.range(required)
  if not range or not range.from or (required:find(" - ", 1, true) and not range.to) then
    return nil, ("invalid version range %q"):format(required)
  end

  local version, err = read_version(module)
  if err then
    return nil, err
  end
  local parsed = type(version) == "string" and vim.version.parse(version, { strict = true })
  if not parsed then
    return nil, ("invalid version metadata (found %s)"):format(tostring(version))
  end
  if not range:has(parsed) then
    return nil, ("requires %s (found %s)"):format(required, version)
  end
  return version
end

return M

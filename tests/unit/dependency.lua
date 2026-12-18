vim.opt.runtimepath:prepend(vim.fn.getcwd())
local test = require("base_tools.test")
test.it("resolves dependency versions without loading plugins", function(t)
  local dependency = require("base_tools.dependency")
  assert(require("base_tools").version == require("base_tools.version"))

  local root = t:tempdir()
  local mounted = root .. "/runtime"
  local lua_path = root .. "/package"
  local original_path = package.path
  vim.fn.mkdir(mounted .. "/lua", "p")
  vim.opt.runtimepath:prepend(mounted)
  package.path = lua_path .. "/?.lua;" .. original_path

  local fixture = "base_tools_version_fixture"
  local fixtures = {
    [fixture] = mounted .. "/lua/" .. fixture .. "/version.lua",
    [fixture .. "_path"] = lua_path .. "/" .. fixture .. "_path/version.lua",
  }
  local function write(name, source)
    local path = fixtures[name]
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    assert(vim.fn.writefile({ source }, path) == 0)
  end
  local function failure(required, needle)
    local version, err = dependency.check(fixture, required)
    assert(version == nil and err:find(needle, 1, true), vim.inspect({ version, err }))
  end
  local function unexpected_load()
    error("version check must bypass module loaders")
  end
  package.preload[fixture] = unexpected_load
  package.preload[fixture .. ".version"] = unexpected_load

  failure("^0.1.0", "version metadata is unavailable")
  write(fixture, 'return "0.1.5"')
  assert(dependency.check(fixture, "^0.1.0") == "0.1.5")
  assert(dependency.check(fixture, "0.1.0 - 0.2.0") == "0.1.5")
  assert(package.loaded[fixture] == nil and package.loaded[fixture .. ".version"] == nil)
  failure("^0.1.6", "requires ^0.1.6 (found 0.1.5)")
  failure("^0.2.0", "requires ^0.2.0 (found 0.1.5)")
  failure("wrong", "invalid version range")
  failure("wrong - 0.2.0", "invalid version range")
  failure("0.1.0 - wrong", "invalid version range")
  package.loaded[fixture .. ".version"] = "0.1.4"
  assert(dependency.check(fixture, "^0.1.0") == "0.1.4")
  package.loaded[fixture .. ".version"] = nil
  write(fixture, 'error("fixture metadata failure")')
  failure("^0.1.0", "fixture metadata failure")
  write(fixture, "return {}")
  failure("^0.1.0", "invalid version metadata")
  write(fixture, 'return "version 0.1.5"')
  failure("^0.1.0", "invalid version metadata")
  write(fixture .. "_path", 'return "1.0.0"')
  assert(dependency.check(fixture .. "_path", "^1.0.0") == "1.0.0")

  package.preload[fixture], package.preload[fixture .. ".version"] = nil, nil
  package.path = original_path
  vim.opt.runtimepath:remove(mounted)
end)
test.run()

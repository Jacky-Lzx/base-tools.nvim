local api = vim.api

---@class BaseTestContext: BaseTestMocks
---@field private cleanups fun()[]
local Context = vim.tbl_extend("error", {}, require("base_tools.test.mock"))
Context.__index = Context

function Context.new()
  return setmetatable({ cleanups = {} }, Context)
end

---@param fn fun()
function Context:defer(fn)
  table.insert(self.cleanups, fn)
end

function Context:cleanup(call)
  while #self.cleanups > 0 do
    local fn = table.remove(self.cleanups)
    call(function()
      fn()
    end, true)
  end
end

---@return string
function Context:tempdir()
  local path = vim.fn.tempname()
  assert(vim.fn.mkdir(path, "p") == 1, path)
  self:defer(function()
    if vim.uv.fs_stat(path) then
      assert(vim.fn.delete(path, "rf") == 0, path)
    end
  end)
  return vim.uv.fs_realpath(path) or path
end

---@param path string
---@param lines string[]
---@return string
function Context:write_file(path, lines)
  path = vim.fn.fnamemodify(path, ":p")
  local fd = assert(vim.uv.fs_open(path, "wx", 384))
  assert(vim.uv.fs_close(fd))
  self:defer(function()
    if vim.uv.fs_lstat(path) then
      assert(vim.uv.fs_unlink(path))
    end
  end)
  assert(vim.fn.writefile(lines, path) == 0, path)
  return path
end

---@param lines? string[]
---@return string
function Context:tempfile(lines)
  return self:write_file(vim.fn.tempname(), lines or {})
end

---@param path string
function Context:chdir(path)
  local old = vim.fn.getcwd()
  vim.fn.chdir(path)
  self:defer(function()
    vim.fn.chdir(old)
  end)
end

---@param name string
---@param value? string
function Context:set_env(name, value)
  local old = vim.env[name]
  vim.env[name] = value
  self:defer(function()
    vim.env[name] = old
  end)
end

---@param name string
---@param value any
function Context:set_option(name, value)
  local old = vim.go[name]
  vim.go[name] = value
  self:defer(function()
    vim.go[name] = old
  end)
end

local function track_buffer(t, buf)
  t:defer(function()
    if api.nvim_buf_is_valid(buf) then
      api.nvim_buf_delete(buf, { force = true })
    end
  end)
  return buf
end

---@param lines? string[]
---@param opts? table<string,any>
---@return integer
function Context:buf(lines, opts)
  local buf = track_buffer(self, api.nvim_create_buf(false, true))
  for k, v in pairs(opts or {}) do
    vim.bo[buf][k] = v
  end
  if lines then
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  end
  return buf
end

---@param opts? vim.api.keyset.win_config
---@return integer
function Context:win(opts)
  local origin = api.nvim_get_current_win()
  local win = api.nvim_open_win(0, true, opts or { split = "below" })
  self:defer(function()
    if api.nvim_win_is_valid(win) then
      api.nvim_win_close(win, true)
    end
    if api.nvim_win_is_valid(origin) then
      api.nvim_set_current_win(origin)
    end
  end)
  return win
end

---@param path string
---@return integer
function Context:edit(path)
  local win, old = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local before = api.nvim_list_bufs()
  local buf = vim.fn.bufadd(path)
  assert(buf > 0, path)
  if not vim.tbl_contains(before, buf) then
    track_buffer(self, buf)
  end
  self:defer(function()
    if api.nvim_win_is_valid(win) and api.nvim_buf_is_valid(old) then
      api.nvim_win_set_buf(win, old)
    end
  end)
  api.nvim_win_set_buf(win, buf)
  return buf
end

function Context:terminal(opts)
  return require("base_tools.test.terminal").new(self, opts)
end

function Context:ui(opts)
  return require("base_tools.test.ui").new(self, opts or {})
end

return Context

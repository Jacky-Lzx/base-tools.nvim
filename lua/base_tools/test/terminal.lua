-- Input goes through the PTY. RPC inspects the same running TUI.
local serialize = require("base_tools.serialize")
local Terminal = {}
Terminal.__index = Terminal
local keys = {
  CR = "\r",
  Esc = "\27",
  Tab = "\t",
  BS = "\127",
  Up = "\27[A",
  Down = "\27[B",
  Left = "\27[D",
  Right = "\27[C",
  F6 = "\27[17~",
}

local function script(code)
  if type(code) == "string" then
    return code
  end
  -- The child may have no plugins on its runtimepath. Run the self-contained
  -- chunk to restore the callback, then forward the RPC arguments to it.
  local encoded = vim.base64.encode(serialize.encode(code))
  return ("local callback = assert(loadstring(vim.base64.decode(%q)))() return callback(...)"):format(encoded)
end

function Terminal:lua(code, ...)
  return vim.rpcrequest(self.channel, "nvim_exec_lua", script(code), { ... })
end
function Terminal:command(cmd)
  return vim.rpcrequest(self.channel, "nvim_command", cmd)
end
function Terminal:eval(expr)
  return vim.rpcrequest(self.channel, "nvim_eval", expr)
end
function Terminal:type(text)
  assert(vim.fn.chansend(self.job, text) > 0, "Terminal closed")
end
function Terminal:press(key)
  local ctrl = key:match("^<[Cc]%-(%a)>$")
  local bytes = ctrl and string.char(ctrl:upper():byte() - 64) or keys[key:match("^<(.+)>$")]
  self:type(assert(bytes, "Unsupported PTY key " .. key))
end
function Terminal:resize(width, height)
  assert(vim.fn.jobresize(self.job, width, height) == 1)
end
function Terminal:screen()
  return self:lua(function()
    vim.cmd.redraw()
    local lines = {}
    for row = 1, vim.o.lines do
      local line = {}
      for col = 1, vim.o.columns do
        line[col] = vim.fn.screenstring(row, col)
      end
      lines[row] = table.concat(line)
    end
    return table.concat(lines, "\n")
  end)
end
function Terminal:wait(predicate, message)
  local ok = vim.wait(self.opts.timeout or 5000, function()
    return self.exit ~= nil or predicate(self)
  end, 15)
  if not ok or self.exit ~= nil then
    error((message or "Terminal wait failed") .. " (exit " .. tostring(self.exit) .. ")\n" .. self.tail, 2)
  end
end
function Terminal:wait_mode(mode)
  self:wait(function()
    return self:eval("mode()") == mode
  end, "Expected mode " .. mode)
end
function Terminal:wait_text(text)
  self:wait(function()
    return self:screen():find(text, 1, true) ~= nil
  end, "Missing text " .. text)
end

function Terminal:close()
  if not self.job then
    return
  end
  if self.exit == nil and self.channel then
    pcall(vim.rpcnotify, self.channel, "nvim_command", "qa!")
  end
  if self.exit == nil and not vim.wait(2500, function()
    return self.exit ~= nil
  end, 10) then
    vim.fn.jobstop(self.job)
    vim.fn.jobwait({ self.job }, 1000)
    error("Terminal did not exit cleanly\n" .. self.tail)
  end
  self.job, self.channel = nil, nil
  assert(self.exit == 0, "Terminal exited with " .. tostring(self.exit) .. "\n" .. self.tail)
end

function Terminal:restart(opts)
  self:close()
  self.opts = opts or self.opts
  local o = self.opts
  self.tail, self.exit = "", nil
  local argv = {
    vim.v.progpath,
    "-u",
    "NONE",
    "-n",
    "-i",
    "NONE",
    "--listen",
    self.socket,
    "--cmd",
    "lua for _,p in ipairs(vim.json.decode(vim.env.BASE_TEST_PATHS)) do vim.opt.rtp:prepend(p) end",
  }
  if o.init then
    vim.list_extend(argv, { "--cmd", "lua " .. script(o.init) })
  end
  vim.list_extend(argv, o.args or {})
  local env = vim.tbl_extend("force", {
    TERM = "xterm-256color",
    NVIM_NOTTYFAST = "1",
    BASE_TEST_PATHS = vim.env.BASE_TEST_PATHS or vim.json.encode({ vim.fn.getcwd() }),
  }, o.env or {})
  local id = vim.fn.jobstart(argv, {
    cwd = o.cwd or vim.fn.getcwd(),
    pty = true,
    width = o.width or 110,
    height = o.height or 30,
    env = env,
    on_stdout = function(_, data)
      self.tail = (self.tail .. table.concat(data, "\n")):sub(-4096)
    end,
    on_exit = function(_, status)
      self.exit = status
    end,
  })
  assert(id > 0, "Failed to launch Neovim")
  self.job = id
  self:wait(function()
    if not self.channel and vim.uv.fs_stat(self.socket) then
      local ok, channel = pcall(vim.fn.sockconnect, "pipe", self.socket, { rpc = true })
      if ok and channel > 0 then
        self.channel = channel
      end
    end
    return self.channel and self:eval("v:vim_did_enter") == 1 and self:eval("len(nvim_list_uis())") > 0
  end, "Neovim TUI failed to start")
  return self
end

function Terminal.new(t, opts)
  -- UNIX socket paths are short even under deeply nested XDG test directories.
  local dir = assert(vim.uv.fs_mkdtemp("/tmp/base-test-XXXXXX"))
  local term = setmetatable({ socket = dir .. "/rpc" }, Terminal)
  t:defer(function()
    vim.fn.delete(dir, "rf")
  end)
  t:defer(function()
    term:close()
  end)
  return term:restart(opts or {})
end
return Terminal

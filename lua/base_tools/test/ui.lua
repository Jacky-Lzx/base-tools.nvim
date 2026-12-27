-- A single composited RGB grid from a clean embedded editor.
local script = require("base_tools.test.script")
local UI = {}
UI.__index = UI

local function clear(ui)
  ui.rows = {}
  for r = 1, ui.height do
    ui.rows[r] = {}
  end
end

local events = {
  grid_clear = clear,
  grid_resize = function(ui, _, width, height)
    ui.width, ui.height = width, height
    clear(ui)
  end,
  default_colors_set = function(ui, fg, bg)
    ui.fg, ui.bg = fg, bg
  end,
  hl_attr_define = function(ui, id, rgb)
    ui.attrs[id] = rgb
  end,
  grid_line = function(ui, _, row, col, cells)
    local line, id = ui.rows[row + 1], 0
    for _, cell in ipairs(cells) do
      id = cell[2] or id
      for _ = 1, cell[3] or 1 do
        col = col + 1
        line[col] = { cell[1], id }
      end
    end
  end,
  grid_scroll = function(ui, _, top, bottom, left, right, delta, cols)
    assert(cols == 0, "Horizontal grid scroll unsupported")
    -- Copy in travel order so later sources are still intact.
    for i = 1, bottom - top do
      local r = delta > 0 and top + i or bottom - i + 1
      local src = r + delta
      local line = src > top and src <= bottom and ui.rows[src]
      for c = left + 1, right do
        ui.rows[r][c] = line and line[c] or nil
      end
    end
  end,
}

local function receive(ui, data)
  local pos = 1
  while pos <= #data do
    local msg
    msg, pos = ui.decode(data, pos)
    if msg then
      if msg[1] == 1 then
        ui.responses[msg[2]] = msg
      elseif msg[2] == "redraw" then
        for _, batch in ipairs(msg[3]) do
          local handle = events[batch[1]]
          if handle then
            for i = 2, #batch do
              handle(ui, unpack(batch[i]))
            end
          end
        end
      elseif msg[1] == 2 then
        table.insert(ui.notifications, msg)
      end
    end
  end
end

function UI:wait(predicate, message)
  local ok = vim.wait(self.timeout, function()
    return self.failure or self.exit or predicate(self)
  end, 10)
  assert(not self.failure, self.failure)
  if self.exit then
    error("Embedded Neovim exited: " .. self.exit.code .. "\n" .. (self.exit.stderr or ""))
  end
  assert(ok, message or "Embedded UI timed out")
end

function UI:request(method, ...)
  self.serial = self.serial + 1
  local id = self.serial
  self.proc:write(vim.mpack.encode({ 0, id, method, { ... } }))
  self:wait(function()
    return self.responses[id]
  end, "Timed out: " .. method)
  local msg = self.responses[id]
  self.responses[id] = nil
  if msg[3] ~= vim.NIL then
    error(method .. ": " .. vim.inspect(msg[3]), 2)
  end
  if msg[4] ~= vim.NIL then
    return msg[4]
  end
end

function UI:wait_notification(name)
  local found
  self:wait(function()
    for i, msg in ipairs(self.notifications) do
      if msg[2] == name then
        found = table.remove(self.notifications, i)
        return true
      end
    end
  end, "Missing notification: " .. name)
  return found[3]
end

function UI:lua(code, ...)
  return self:request("nvim_exec_lua", script(code), { ... })
end

function UI:input(keys)
  assert(self:request("nvim_input", keys) == #keys, "Incomplete input")
end

function UI:resize(width, height)
  self:request("nvim_ui_try_resize", width, height)
end

local blank = { " ", 0 }
function UI:cell(row, col)
  assert(self.rows[row] and col >= 1 and col <= self.width, "Cell outside grid")
  local cell = self.rows[row][col] or blank
  local attr = self.attrs[cell[2]] or {}
  local fg, bg = attr.foreground or self.fg, attr.background or self.bg
  if attr.reverse then
    fg, bg = bg, fg
  end
  return { text = cell[1], foreground = fg, background = bg }
end

local function line_text(ui, row)
  local parts = {}
  for col = 1, ui.width do
    parts[col] = (row[col] or blank)[1]
  end
  return table.concat(parts)
end

function UI:screen()
  local lines = {}
  for r, row in ipairs(self.rows) do
    lines[r] = line_text(self, row)
  end
  return table.concat(lines, "\n")
end

function UI:wait_text(text)
  self:wait(function()
    return self:screen():find(text, 1, true)
  end, "Missing text: " .. text)
end

function UI:assert_text_color(text, expected)
  assert(text ~= "" and (expected.foreground or expected.background), "Expected text and RGB color")
  local found = false
  for r, row in ipairs(self.rows) do
    local line = line_text(self, row)
    local first, last = line:find(text, 1, true)
    local offset = 1
    for col = 1, self.width do
      if not first then
        break
      end
      local size = #(row[col] or blank)[1]
      if size > 0 and offset >= first then
        found = true
        local cell = self:cell(r, col)
        for field, value in pairs(expected) do
          assert(
            cell[field] == value,
            ("%s at %d,%d: expected %s #%06x, got #%06x"):format(text, r, col, field, value, cell[field])
          )
        end
      end
      offset = offset + size
      if offset > last then
        first, last = line:find(text, offset, true)
      end
    end
  end
  assert(found, "Missing text: " .. text .. "\n" .. self:screen())
end

function UI:close()
  if self.exit then
    return
  end
  self.proc:write(vim.mpack.encode({ 2, "nvim_command", { "qa!" } }))
  local result = self.proc:wait(1500)
  assert(result.code == 0, "Embedded editor failed to close: " .. (result.stderr or ""))
end

function UI.new(t, opts)
  local ui = setmetatable({
    timeout = opts.timeout or 5000,
    serial = 0,
    decode = vim.mpack.Unpacker(),
    responses = {},
    notifications = {},
    attrs = {},
    rows = {},
  }, UI)
  ui.proc = vim.system({ vim.v.progpath, "--embed", "--clean", "-n" }, {
    stdin = true,
    cwd = opts.cwd,
    env = opts.env,
    stdout = function(err, data)
      if err then
        ui.failure = err
      end
      if data and not ui.failure then
        local ok, failure = pcall(receive, ui, data)
        if not ok then
          ui.failure = failure
        end
      end
    end,
  }, function(result)
    ui.exit = result
  end)
  t:defer(function()
    ui:close()
  end)
  ui:request("nvim_ui_attach", opts.width or 110, opts.height or 30, { rgb = true, ext_linegrid = true })
  ui:lua(function()
    for _, path in ipairs(vim.json.decode(vim.env.BASE_TEST_PATHS or "[]")) do
      vim.opt.rtp:prepend(path)
    end
  end)
  return ui
end

return UI

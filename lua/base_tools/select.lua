local api = vim.api
local Context = require("base_tools.context")
local float = require("base_tools.float")
local layout = require("base_tools.input.layout")
local ns = api.nvim_create_namespace("base_tools.select")
local shortcut_ns = api.nvim_create_namespace("base_tools.select.shortcuts")
local M = {}

local default_highlights = {
  BaseToolsSelectNormal = "NormalFloat",
  BaseToolsSelectBorder = "FloatBorder",
  BaseToolsSelectTitle = "FloatTitle",
  BaseToolsSelectSelected = "PmenuSel",
}
local default_winhighlight =
  "Normal:BaseToolsSelectNormal,FloatBorder:BaseToolsSelectBorder,FloatTitle:BaseToolsSelectTitle"

---@class base_tools.SelectStyle
---@field border? string|string[] Float border. Defaults to "rounded".
---@field winblend? integer Float transparency. Defaults to 0.
---@field winhighlight? string Window-local highlight remapping.
---@field selected_hl? string Active choice highlight. Defaults to "BaseToolsSelectSelected".
---@field show_shortcuts? boolean Show underlined shortcuts after labels. Defaults to true for confirm().
---@field hide_cursor? boolean Hide the Normal-mode cursor while focused. Defaults to true for confirm().

---@class base_tools.SelectChoice
---@field label string Single-line choice.
---@field key? string One ASCII letter or digit that confirms this choice.

---@class base_tools.SelectOptions
---@field prompt string Question or instruction above the choices.
---@field choices base_tools.SelectChoice[]
---@field default? integer Initially selected choice, defaulting to 1.
---@field title? string Border title, defaulting to "Select".
---@field block_global_keymaps? boolean Shadow existing global Normal-mode mappings. Defaults to false.
---@field style? base_tools.SelectStyle
---@field context? base_tools.Context

---@class base_tools.SelectHandle
---@field cancel fun() Close the window and report cancellation.

local function block_global_keymaps(buf)
  local local_maps = {}
  for _, mapping in ipairs(api.nvim_buf_get_keymap(buf, "n")) do
    local_maps[mapping.lhs] = true
  end
  for _, mapping in ipairs(api.nvim_get_keymap("n")) do
    local lhs = mapping.lhs
    if not local_maps[lhs] and not lhs:find("<Plug>", 1, true) then
      pcall(vim.keymap.set, "n", lhs, "<Nop>", { buffer = buf })
    end
  end
end

local function content(prompt, labels, width)
  local pad = width >= 8 and "  " or ""
  local lines = { "" }
  for _, line in ipairs(prompt) do
    lines[#lines + 1] = pad .. line
  end
  lines[#lines + 1] = ""

  local positions = {}
  local horizontal = vim.fn.strdisplaywidth(table.concat(labels, "  ")) + #pad * 2 <= width
  local buttons = pad
  for index, label in ipairs(labels) do
    positions[index] = { row = #lines, first = #buttons, last = #buttons + #label }
    buttons = buttons .. label
    if horizontal and index < #labels then
      buttons = buttons .. "  "
    else
      lines[#lines + 1] = buttons
      buttons = pad
    end
  end
  lines[#lines + 1] = ""
  return lines, positions
end

--- Open a focused choice window and report its selected index after cleanup.
--- Cancellation reports nil.
---@param opts base_tools.SelectOptions
---@param on_choice fun(index: integer?)
---@return base_tools.SelectHandle
function M.open(opts, on_choice)
  local context = type(opts) == "table" and opts.context or nil
  local check = Context.checker(context, "select.open")
  check(type(opts) == "table", "Expected selection options")
  check(type(on_choice) == "function", "Expected a selection callback")
  check(type(opts.prompt) == "string" and opts.prompt ~= "", "Expected a selection prompt")
  check(opts.title == nil or type(opts.title) == "string", "Expected a title string")
  check(type(opts.choices) == "table" and vim.islist(opts.choices) and #opts.choices > 0, "Expected a list of choices")

  check(opts.style == nil or type(opts.style) == "table", "Expected a selection style")
  check(
    opts.block_global_keymaps == nil or type(opts.block_global_keymaps) == "boolean",
    "Expected a boolean for block_global_keymaps"
  )
  local appearance = opts.style or {}
  check(
    appearance.hide_cursor == nil or type(appearance.hide_cursor) == "boolean",
    "Expected a boolean for hide_cursor"
  )
  check(
    appearance.selected_hl == nil or type(appearance.selected_hl) == "string" and appearance.selected_hl ~= "",
    "Expected a selection highlight group"
  )

  check(
    appearance.show_shortcuts == nil or type(appearance.show_shortcuts) == "boolean",
    "Expected a boolean for show_shortcuts"
  )

  local count = #opts.choices
  local selected = opts.default == nil and 1 or opts.default
  check(
    type(selected) == "number" and selected % 1 == 0 and selected >= 1 and selected <= count,
    "Default choice is out of range"
  )
  local labels, keys, offsets = {}, {}, {}
  for index, choice in ipairs(opts.choices) do
    check(
      type(choice) == "table"
        and type(choice.label) == "string"
        and choice.label:match("%S")
        and not choice.label:find("[\r\n]"),
      "Expected a single-line choice label"
    )
    local label = " " .. vim.fn.strtrans(choice.label)
    if choice.key ~= nil then
      check(type(choice.key) == "string" and choice.key:match("^[a-zA-Z0-9]$"), "Expected an ASCII letter or digit")
      local key = choice.key:lower()
      check(keys[key] == nil, "Duplicate choice key: " .. key)
      keys[key] = index
      if appearance.show_shortcuts then
        label = label .. " ("
        offsets[index] = #label
        label = label .. choice.key .. ")"
      end
    end
    labels[index] = label .. " "
  end

  local prompt = vim.tbl_map(vim.fn.strtrans, vim.split(opts.prompt, "\n", { plain = true }))
  local width = vim.fn.strdisplaywidth(table.concat(labels, "  "))
  for _, line in ipairs(prompt) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  local style = layout.resolve({
    row = "center",
    width = width + 4,
    min_width = 24,
    max_width = 72,
    max_height = 14,
    title = " " .. vim.fn.strtrans(opts.title or "Select") .. " ",
    title_pos = "left",
    border = appearance.border,
    winblend = appearance.winblend,
    winhighlight = appearance.winhighlight or default_winhighlight,
  })

  local lines, positions
  local function geometry()
    local config = layout.input(style, function(available)
      lines, positions = content(prompt, labels, available)
      local rows = 0
      for _, line in ipairs(lines) do
        rows = rows + math.max(1, math.ceil(vim.fn.strdisplaywidth(line) / available))
      end
      return rows
    end, nil, true)
    config.noautocmd = nil
    return config
  end

  for group, link in pairs(default_highlights) do
    api.nvim_set_hl(0, group, { default = true, link = link })
  end

  api.nvim_set_hl(0, "BaseToolsSelectShortcut", { default = true, underline = true })

  local win_options = layout.win_options(style)
  win_options.wrap = true
  win_options.linebreak = false
  win_options.smoothscroll = true
  win_options.winfixbuf = true
  win_options.cursorline = false
  local window = float.open({
    context = context,
    config = geometry(),
    enter = true,
    buf_options = { swapfile = false, undolevels = -1 },
    win_options = win_options,
  })
  local group
  local previous_cursor, hidden_cursor
  local settled = false
  local function restore_cursor()
    if hidden_cursor and vim.o.guicursor == hidden_cursor then
      vim.o.guicursor = previous_cursor
    end
    hidden_cursor = nil
  end
  local function release()
    if settled then
      return false
    end
    settled = true
    restore_cursor()
    if group then
      api.nvim_del_augroup_by_id(group)
    end
    window:close()
    return true
  end

  local function finish(index)
    if release() then
      on_choice(index)
    end
  end
  local function cancel()
    finish(nil)
  end
  local function highlight()
    local position = positions[selected]
    api.nvim_buf_clear_namespace(window.buf, ns, 0, -1)
    api.nvim_buf_set_extmark(window.buf, ns, position.row, position.first, {
      end_col = position.last,
      hl_group = appearance.selected_hl or "BaseToolsSelectSelected",
    })
    api.nvim_win_set_cursor(window.win, { position.row + 1, position.first })
  end
  local function draw()
    vim.bo[window.buf].modifiable = true
    api.nvim_buf_set_lines(window.buf, 0, -1, false, lines)
    vim.bo[window.buf].modifiable = false
    api.nvim_buf_clear_namespace(window.buf, shortcut_ns, 0, -1)
    for index, offset in pairs(offsets) do
      local position = positions[index]
      local col = position.first + offset
      api.nvim_buf_set_extmark(window.buf, shortcut_ns, position.row, col, {
        end_col = col + 1,
        hl_group = "BaseToolsSelectShortcut",
        priority = 110,
      })
    end
    highlight()
  end
  local function map(key, action, desc)
    window:map("n", key, action, { nowait = true, silent = true, desc = desc })
  end

  local ok, err = pcall(function()
    draw()
    if opts.block_global_keymaps then
      block_global_keymaps(window.buf)
    end
    local function move(offset)
      selected = (selected - 1 + offset) % count + 1
      highlight()
    end
    for _, key in ipairs({ "<Left>", "<Up>", "h" }) do
      if not keys[key] then
        map(key, function()
          move(-1)
        end, "Previous choice")
      end
    end
    for _, key in ipairs({ "<Right>", "<Down>", "l" }) do
      if not keys[key] then
        map(key, function()
          move(1)
        end, "Next choice")
      end
    end
    map("<CR>", function()
      finish(selected)
    end, "Confirm choice")
    map("<Esc>", cancel, "Cancel selection")
    for key, index in pairs(keys) do
      local function choose()
        finish(index)
      end
      map(key, choose, opts.choices[index].label)
      if key ~= key:upper() then
        map(key:upper(), choose, opts.choices[index].label)
      end
    end

    group = api.nvim_create_augroup("BaseToolsSelect" .. window.buf, { clear = true })
    api.nvim_create_autocmd({ "WinLeave", "BufWipeout" }, {
      group = group,
      buffer = window.buf,
      callback = function()
        restore_cursor()
        vim.schedule(cancel)
      end,
    })
    api.nvim_create_autocmd("WinClosed", {
      group = group,
      pattern = tostring(window.win),
      callback = function()
        restore_cursor()
        vim.schedule(cancel)
      end,
    })
    api.nvim_create_autocmd("VimResized", {
      group = group,
      callback = function()
        if window:update(geometry()) then
          draw()
        end
      end,
    })
    if appearance.hide_cursor then
      local cursor_group = "BaseToolsSelectHiddenCursor"
      api.nvim_set_hl(0, cursor_group, { reverse = true, blend = 100 })
      previous_cursor = vim.o.guicursor
      local prefix = previous_cursor == "" and "" or previous_cursor .. ","
      hidden_cursor = prefix .. "n:" .. cursor_group .. "/" .. cursor_group
      vim.o.guicursor = hidden_cursor
    end
  end)
  if not ok then
    release()
    error(err, 0)
  end

  return { cancel = cancel }
end

---@class base_tools.ConfirmOptions
---@field prompt string
---@field title? string Border title. Defaults to "Confirm".
---@field yes_label? string Affirmative choice. Defaults to "Yes".
---@field no_label? string Negative choice. Defaults to "No".
---@field yes_key? string|false Affirmative shortcut. Defaults to "y". Pass false to disable it.
---@field no_key? string|false Negative shortcut. Defaults to "n". Pass false to disable it.
---@field block_global_keymaps? boolean Shadow existing global Normal-mode mappings. Defaults to true.
---@field style? base_tools.SelectStyle
---@field context? base_tools.Context

local function shortcut(value, fallback)
  if value == nil then
    return fallback
  end
  return value or nil
end

--- Ask for confirmation with the negative choice selected by default.
--- The callback receives true on acceptance or false on rejection or cancellation.
---@param opts base_tools.ConfirmOptions
---@param on_choice fun(accepted: boolean)
---@return base_tools.SelectHandle
function M.confirm(opts, on_choice)
  local context = type(opts) == "table" and opts.context or nil
  local check = Context.checker(context, "select.confirm")
  check(type(opts) == "table", "Expected confirmation options")
  check(type(on_choice) == "function", "Expected a confirmation callback")
  check(opts.style == nil or type(opts.style) == "table", "Expected a selection style")
  return M.open({
    context = context,
    prompt = opts.prompt,
    title = opts.title == nil and "Confirm" or opts.title,
    style = vim.tbl_extend("force", { hide_cursor = true, show_shortcuts = true }, opts.style or {}),
    block_global_keymaps = opts.block_global_keymaps == nil and true or opts.block_global_keymaps,
    choices = {
      { label = opts.yes_label == nil and "Yes" or opts.yes_label, key = shortcut(opts.yes_key, "y") },
      { label = opts.no_label == nil and "No" or opts.no_label, key = shortcut(opts.no_key, "n") },
    },
    default = 2,
  }, function(index)
    on_choice(index == 1)
  end)
end

return M

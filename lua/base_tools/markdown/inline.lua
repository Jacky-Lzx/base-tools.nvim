local M = {}

local function push(chunks, text, group, style)
  if text == "" then
    return
  end
  local last = chunks[#chunks]
  if last and last[2] == group and last[3] == style then
    last[1] = last[1] .. text
  else
    chunks[#chunks + 1] = { text, group, style }
  end
end

local function run(text, position, character)
  local finish = position
  while text:sub(finish, finish) == character do
    finish = finish + 1
  end
  return finish - position
end

local function code_end(text, position, count, work)
  local i = position + count
  while i <= #text do
    if work.remaining <= 0 then
      return
    end
    local found = text:find("`", i, true)
    if not found then
      work.remaining = work.remaining - (#text - i + 1)
      return
    end
    local size = run(text, found, "`")
    work.remaining = work.remaining - (found - i + size)
    if size == count then
      return found
    end
    i = found + size
  end
end

local function neighbour(text, position, before)
  if position < 1 or position > #text then
    return ""
  end
  if before then
    local last = position
    while position > 1 and text:byte(position) >= 128 and text:byte(position) < 192 do
      position = position - 1
    end
    return text:sub(position, last)
  end
  local byte = text:byte(position)
  local size = byte < 128 and 1 or byte < 224 and 2 or byte < 240 and 3 or 4
  return text:sub(position, position + size - 1)
end

local function flanking(text, position, count, marker)
  local previous = neighbour(text, position - 1, true)
  local following = neighbour(text, position + count, false)
  local prev_class, next_class = vim.fn.charclass(previous), vim.fn.charclass(following)
  local prev_space = previous == "" or previous:match("%s") ~= nil or prev_class == 0
  local next_space = following == "" or following:match("%s") ~= nil or next_class == 0
  local prev_punct = previous:match("%p") ~= nil or prev_class == 1
  local next_punct = following:match("%p") ~= nil or next_class == 1
  local left = not next_space and (not next_punct or prev_space or prev_punct)
  local right = not prev_space and (not prev_punct or next_space or next_punct)
  if marker == "_" then
    return left and (not right or prev_punct), right and (not left or next_punct)
  end
  return left, right
end

local function link_end(text, position, work)
  local depth, i = 1, position + 1
  while i <= #text and work.remaining > 0 do
    work.remaining = work.remaining - 1
    local char = text:sub(i, i)
    if char == "\\" then
      i = i + 2
    elseif char == "`" then
      local count = run(text, i, "`")
      local finish = code_end(text, i, count, work)
      i = finish and (finish + count) or (i + count)
    else
      if char == "[" then
        depth = depth + 1
      end
      if char == "]" then
        depth = depth - 1
      end
      if depth == 0 then
        break
      end
      i = i + 1
    end
  end
  if depth ~= 0 or text:sub(i + 1, i + 1) ~= "(" then
    return
  end
  local label_end, target_start = i, i + 2
  depth, i = 1, target_start
  while i <= #text and work.remaining > 0 do
    work.remaining = work.remaining - 1
    local char = text:sub(i, i)
    if char == "\\" then
      i = i + 2
    else
      if char == "(" then
        depth = depth + 1
      end
      if char == ")" then
        depth = depth - 1
      end
      if depth == 0 then
        if i > target_start then
          return label_end, i
        end
        return
      end
      i = i + 1
    end
  end
end

local inline
inline = function(text, base, depth, work, source)
  if depth > 8 then
    return { { text, base } }, source and { { col = 0, finish = #text, hl = base } } or nil
  end
  local tokens, start, i = {}, 1, 1
  local function literal(finish)
    if finish >= start then
      tokens[#tokens + 1] = { text = text:sub(start, finish), group = base, col = start - 1, finish = finish }
    end
  end
  while i <= #text do
    if work.remaining <= 0 then
      break
    end
    local char, next_position = text:sub(i, i)
    local token
    if char == "\\" and text:sub(i + 1, i + 1):match("%p") then
      token, next_position =
        { text = text:sub(i + 1, i + 1), group = base, content_col = i, content_end = i + 1 }, i + 2
    elseif char == "`" then
      local count = run(text, i, char)
      local finish = code_end(text, i, count, work)
      if finish then
        local code = text:sub(i + count, finish - 1)
        local content_col, content_end = i + count - 1, finish - 1
        if code:sub(1, 1) == " " and code:sub(-1) == " " and code:find("[^ ]") then
          code = code:sub(2, -2)
          content_col, content_end = content_col + 1, content_end - 1
        end
        token, next_position =
          {
            text = code,
            group = work.code,
            content_col = content_col,
            content_end = content_end,
          }, finish + count
      else
        -- Unmatched runs stay literal and must not be reconsidered one tick at a time.
        token, next_position = { text = string.rep(char, count), group = base }, i + count
      end
    elseif char == "[" and text:sub(i - 1, i - 1) ~= "!" then
      local label_end, finish = link_end(text, i, work)
      if label_end and label_end > i + 1 then
        local children, spans = inline(text:sub(i + 1, label_end - 1), work.link, depth + 1, work, source)
        token = { children = children, spans = spans, label_col = i, label_end = label_end - 1 }
        next_position = finish + 1
      end
    elseif char == "*" or char == "_" or char == "~" then
      local count = run(text, i, char)
      if char ~= "~" or count == 2 then
        local open, close = flanking(text, i, count, char)
        token = {
          marker = char,
          count = count,
          remaining = count,
          open = open,
          close = close,
          group = base,
        }
        next_position = i + count
      else
        token, next_position = { text = string.rep(char, count), group = base }, i + count
      end
    end
    if token then
      literal(i - 1)
      token.col, token.finish = i - 1, next_position - 1
      tokens[#tokens + 1] = token
      i, start = next_position, next_position
    else
      i = i + 1
    end
  end
  literal(#text)
  local stacks, changes = { ["*"] = {}, ["_"] = {}, ["~"] = {} }, {}
  local function change(position, style, amount)
    changes[position] = changes[position] or {}
    changes[position][style] = (changes[position][style] or 0) + amount
  end
  local budget = #text * 8
  for index, token in ipairs(tokens) do
    if token.marker then
      local stack = stacks[token.marker]
      while token.close and token.remaining > 0 and #stack > 0 and budget > 0 do
        local matched = false
        for j = #stack, 1, -1 do
          budget = budget - 1
          local opening = tokens[stack[j]]
          local odd = token.marker ~= "~"
            and (opening.close or token.open)
            and (opening.count + token.count) % 3 == 0
            and (opening.count % 3 ~= 0 or token.count % 3 ~= 0)
          if opening.remaining > 0 and not odd then
            local size = opening.remaining >= 2 and token.remaining >= 2 and 2 or 1
            local style = token.marker == "~" and "Strike" or size == 2 and "Bold" or "Italic"
            change(stack[j] + 1, style, 1)
            change(index, style, -1)
            opening.remaining, token.remaining = opening.remaining - size, token.remaining - size
            opening.open_used = (opening.open_used or 0) + size
            token.close_used = (token.close_used or 0) + size
            if opening.remaining == 0 then
              table.remove(stack, j)
            end
            matched = true
            break
          end
          if budget <= 0 then
            break
          end
        end
        if not matched then
          break
        end
      end
      if token.open and token.remaining > 0 then
        stack[#stack + 1] = index
      end
    end
  end
  local chunks, active = {}, { Bold = 0, Italic = 0, Strike = 0 }
  local spans = source and {} or nil
  local function span(col, finish, group, style, conceal)
    if spans and finish > col then
      spans[#spans + 1] = { col = col, finish = finish, hl = group, style = style, conceal = conceal }
    end
  end
  local function combine(style, other)
    local result = ""
    for _, name in ipairs({ "Bold", "Italic", "Strike" }) do
      if (style and style:find(name, 1, true)) or (other and other:find(name, 1, true)) then
        result = result .. name
      end
    end
    return result ~= "" and result or nil
  end
  for index, token in ipairs(tokens) do
    for name, amount in pairs(changes[index] or {}) do
      active[name] = active[name] + amount
    end
    local style = (active.Bold > 0 and "Bold" or "")
      .. (active.Italic > 0 and "Italic" or "")
      .. (active.Strike > 0 and "Strike" or "")
    style = style ~= "" and style or nil
    if token.children then
      for _, child in ipairs(token.children) do
        push(chunks, child[1], child[2], combine(style, child[3]))
      end
      span(token.col, token.label_col, work.conceal, nil, true)
      span(token.label_end, token.finish, work.conceal, nil, true)
      for _, child in ipairs(token.spans or {}) do
        span(
          child.col + token.label_col,
          child.finish + token.label_col,
          child.hl,
          not child.conceal and combine(style, child.style) or nil,
          child.conceal
        )
      end
    else
      push(chunks, token.marker and string.rep(token.marker, token.remaining) or token.text, token.group, style)
      local col = token.content_col or (token.col + (token.close_used or 0))
      local finish = token.content_end or (token.finish - (token.open_used or 0))
      span(token.col, col, work.conceal, nil, true)
      span(col, finish, token.group, style)
      span(finish, token.finish, work.conceal, nil, true)
    end
  end
  return chunks, spans
end

---@class base_tools.InlineSpan
---@field row integer Zero-based source line.
---@field col integer Zero-based start byte.
---@field finish integer Exclusive end byte.
---@field hl string
---@field style? string
---@field conceal? boolean

--- Parse inline markup without a buffer. Leave fenced blocks literal.
---@param text string
---@param opts? {base?:string, enabled?:boolean, source?:boolean, groups?:{code?:string, link?:string, conceal?:string}}
---@return base_tools.TextChunk[] chunks
---@return base_tools.InlineSpan[]? spans
function M.parse(text, opts)
  opts = opts or {}
  local base, enabled, source = opts.base or "Normal", opts.enabled, opts.source
  if enabled == false and not source then
    return { { text, base } }
  end
  local chunks, fence, fence_size = {}, nil, nil
  local spans = source and {} or nil
  local groups = opts.groups or {}
  local work = {
    remaining = math.max(256, #text * 8),
    code = groups.code or "@markup.raw",
    link = groups.link or "@markup.link.label",
    conceal = groups.conceal or "Conceal",
  }
  for index, line in ipairs(vim.split(text, "\n", { plain = true })) do
    if index > 1 then
      push(chunks, "\n", base)
    end
    local marker = line:match("^ ? ? ?(```+)") or line:match("^ ? ? ?(~~~+)")
    local line_spans
    if enabled == false then
      push(chunks, line, base)
    elseif fence then
      push(chunks, line, base)
      if marker and marker:sub(1, 1) == fence and #marker >= fence_size and line:match("^%s*" .. marker .. "%s*$") then
        fence, fence_size = nil, nil
      end
    elseif marker then
      fence, fence_size = marker:sub(1, 1), #marker
      push(chunks, line, base)
    else
      local line_chunks
      line_chunks, line_spans = inline(line, base, 0, work, source)
      for _, chunk in ipairs(line_chunks) do
        push(chunks, chunk[1], chunk[2], chunk[3])
      end
    end
    if spans then
      line_spans = line_spans or { { col = 0, finish = #line, hl = base } }
      for _, mark in ipairs(line_spans) do
        if mark.finish > mark.col then
          mark.row = index - 1
          spans[#spans + 1] = mark
        end
      end
    end
  end
  return chunks, spans
end

return M

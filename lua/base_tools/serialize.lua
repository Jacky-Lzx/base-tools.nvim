-- Transfer Lua configuration to another instance of the same Neovim executable.
-- Preserve shared tables and Lua closure upvalues without running them in the UI.
local M = {}

---Encode trusted values for another instance of the same Neovim executable.
---Tables are copied by raw entries only. Globals resolve in the receiving instance.
---@param value any
---@return string
function M.encode(value)
  local upvalues = {}
  local objects, lines, count = {}, { "local objects = {}" }, 0
  local encode
  encode = function(item)
    local kind = type(item)
    if kind == "nil" or kind == "boolean" then
      return tostring(item)
    elseif kind == "number" then
      if item ~= item then
        return "(0/0)"
      elseif math.abs(item) == math.huge then
        return item < 0 and "(-1/0)" or "(1/0)"
      end
      return string.format("%.17g", item)
    elseif kind == "string" then
      return string.format("%q", item)
    end
    assert(kind == "table" or kind == "function", "cannot serialize " .. kind)
    if objects[item] then
      return objects[item]
    end
    count = count + 1
    local ref = "objects[" .. count .. "]"
    objects[item] = ref
    if kind == "table" then
      lines[#lines + 1] = ref .. " = {}"
      for key, field in next, item do
        local left, right = encode(key), encode(field)
        lines[#lines + 1] = ref .. "[" .. left .. "] = " .. right
      end
    else
      assert(debug.getinfo(item, "S").what ~= "C", "cannot serialize a C function")
      lines[#lines + 1] = ref .. " = assert(loadstring(" .. string.format("%q", string.dump(item)) .. "))"
      local i = 1
      while true do
        local name, field = debug.getupvalue(item, i)
        if not name then
          break
        end
        -- Record the cell before descending into mutually recursive closures.
        local id = debug.upvalueid(item, i)
        local slot = ref .. ", " .. i
        if upvalues[id] then
          lines[#lines + 1] = "debug.upvaluejoin(" .. slot .. ", " .. upvalues[id] .. ")"
        else
          upvalues[id] = slot
          local right = encode(field)
          lines[#lines + 1] = "debug.setupvalue(" .. slot .. ", " .. right .. ")"
        end
        i = i + 1
      end
    end
    return ref
  end
  local root = encode(value)
  lines[#lines + 1] = "return " .. root
  return table.concat(lines, "\n")
end

---Execute a trusted chunk produced by encode. Never pass untrusted input.
---@param source string
---@return any
function M.decode(source)
  return assert(loadstring(source))()
end

return M

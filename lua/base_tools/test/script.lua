local serialize = require("base_tools.serialize")
return function(code)
  if type(code) == "string" then
    return code
  end
  -- The child may have no plugins on its runtimepath. Run the self-contained
  -- chunk to restore the callback, then forward the RPC arguments to it.
  local encoded = vim.base64.encode(serialize.encode(code))
  return ("local callback = assert(loadstring(vim.base64.decode(%q)))() return callback(...)"):format(encoded)
end

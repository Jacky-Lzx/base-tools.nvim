-- Standalone entry point, also distributed to plugin test suites.
local M = {}

function M.options(args)
  local opts = {}
  local i = 1
  while i <= #args do
    local key = args[i]
    if key == "--list" or key == "--check" or key == "--keep" or key == "--locked" or key == "--remote" then
      opts[key:sub(3)] = true
    elseif key == "--filter" or key == "--output" then
      i = i + 1
      assert(args[i] and args[i] ~= "" and not args[i]:match("^%-%-"), "Missing value for " .. key)
      opts[key:sub(3)] = args[i]
    else
      assert(not key:match("^%-") and not opts.target, "Unexpected argument: " .. key)
      opts.target = key
    end
    i = i + 1
  end
  assert(
    not opts.remote or (not opts.locked and opts.target ~= "fixtures"),
    "--remote cannot be combined with --locked or fixtures"
  )
  return opts
end

return M

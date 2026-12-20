local test = require("base_tools.test")
test.it("types, resizes and restarts a PTY with RPC attached", function(t)
  local term = t:terminal({ width = 90, height = 24 })
  term:type("ihello")
  term:wait_mode("i")
  term:wait_text("hello")
  term:press("<Esc>")
  term:wait_mode("n")
  term:resize(42, 18)
  term:wait(function()
    return term:eval("&columns") == 42 and term:eval("&lines") == 18
  end)
  term:command("let g:probe = 42")
  test.eq(42, term:eval("g:probe"))
  term:restart()
  test.eq(0, term:eval("exists('g:probe')"))
  test.eq(
    "ok",
    term:lua(function(value)
      return value
    end, "ok")
  )
end)

test.it("transfers init and RPC closures with an isolated runtimepath", function(t)
  local config = { prefix = "hello" }
  local term = t:terminal({
    env = { BASE_TEST_PATHS = "[]" },
    init = function()
      vim.g.greeting = config.prefix
      config.prefix = "child"
    end,
  })
  test.eq("hello", term:lua("return vim.g.greeting"))
  test.eq("hello", config.prefix)
  local suffix = "!"
  local result = term:lua(function(name)
    config.prefix = vim.g.greeting .. " " .. name .. suffix
    return config.prefix
  end, "Neovim")
  test.eq("hello Neovim!", result)
  test.eq("hello", config.prefix)

  local native = print
  local ok, err = pcall(term.lua, term, function()
    native()
  end)
  assert(not ok and tostring(err):find("C function", 1, true))
  test.eq("still running", term:lua("return ...", "still running"))
end)

test.run()

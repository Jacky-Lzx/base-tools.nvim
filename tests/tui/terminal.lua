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
test.run()

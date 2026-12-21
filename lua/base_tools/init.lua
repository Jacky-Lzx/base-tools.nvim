if vim.fn.has("nvim-0.13") ~= 1 then
  error("base-tools requires Neovim 0.13+")
end

return { version = require("base_tools.version") }

local M = {}
local function read(path)
  return table.concat(vim.fn.readfile(path), "\n") .. "\n"
end

local function headings(text)
  local ids, counts = {}, {}
  for title in ("\n" .. text):gmatch("\n#+ *([^\n]+)") do
    local id = title:gsub("%[([^%]]+)%]%([^%)]*%)", "%1"):lower():gsub("[^%w_\128-\255 -]", ""):gsub(" ", "-")
    local n = counts[id] or 0
    counts[id] = n + 1
    ids[n == 0 and id or id .. "-" .. n] = true
  end
  for id in text:gmatch([[<a%s+[%w]+=["']([^"']+)]]) do
    ids[id] = true
  end
  return ids
end

local function markdown(path)
  local text = read(path):gsub("```.-```", ""):gsub("`[^`\n]+`", "")
  for url in text:gmatch("%[[^%]\n]*%]%(%s*<?([^%s>%)]+)") do
    if not url:match("^%a[%w+.-]*:") and not url:match("^//") then
      local file, anchor = url:match("^([^#]*)#?(.*)$")
      file = vim.uri_decode(file:gsub("%?.*$", ""))
      local target = file == "" and path or vim.fs.joinpath(vim.fs.dirname(path), file)
      assert(vim.uv.fs_stat(target), path .. ": missing target " .. url)
      if anchor ~= "" and target:match("%.md$") then
        assert(headings(read(target):gsub("```.-```", ""))[vim.uri_decode(anchor)], path .. ": missing heading " .. url)
      end
    end
  end
end

local function help(root, prefix, temp)
  local doc = temp .. "/doc"
  vim.fn.mkdir(doc, "p")
  local tags, links = {}, {}
  for _, path in ipairs(vim.fn.glob(root .. "/doc/*.txt", false, true)) do
    local name = vim.fs.basename(path)
    local text = read(path)
    assert(vim.startswith(text, "*" .. name .. "*\t"), name .. ": expected filename tag")
    assert(text:find("vim:tw=78:ts=8:noet:ft=help:norl:", 1, true), name .. ": missing modeline")
    for tag in (" " .. text):gmatch("%s%*([^%s*]+)%*%f[%s]") do
      assert(not tags[tag], "Duplicate tag " .. tag)
      tags[tag] = true
    end
    for tag in text:gmatch("|([^%s|]+)|") do
      if tag == prefix or vim.startswith(tag, prefix .. "-") then
        links[tag] = true
      end
    end
    assert(vim.uv.fs_copyfile(path, doc .. "/" .. name))
  end
  for tag in pairs(links) do
    assert(tags[tag], "Unresolved help link " .. tag)
  end
  vim.opt.rtp:prepend(temp)
  vim.cmd.helptags(vim.fn.fnameescape(doc))
  for _, suffix in ipairs({ "", "-quickstart", "-commands", "-options", "-api", "-lifecycle", "-troubleshooting" }) do
    local tag = prefix .. suffix
    assert(tags[tag], "Missing help entry " .. tag)
  end
  for _, line in ipairs(vim.fn.readfile(doc .. "/tags")) do
    local tag = assert(line:match("^%S+"))
    vim.cmd.help(tag)
    assert(
      vim.bo.buftype == "help"
        and vim.startswith(vim.api.nvim_buf_get_name(0), doc .. "/")
        and vim.api.nvim_get_current_line():find("*" .. tag .. "*", 1, true),
      "Wrong help entry " .. tag
    )
    vim.cmd.helpclose()
  end
end

function M.check(t)
  local root = vim.fn.getcwd()
  local readme = read(root .. "/README.md")
  markdown(root .. "/README.md")
  for _, file in ipairs({ "tests/README.md", "examples/README.md", "lua/snippet_collections/README.md" }) do
    if vim.fn.filereadable(root .. "/" .. file) == 1 then
      markdown(root .. "/" .. file)
    end
  end
  for _, dir in ipairs({ "doc", "docs" }) do
    for _, path in ipairs(vim.fn.glob(root .. "/" .. dir .. "/**/*.md", false, true)) do
      markdown(path)
    end
  end
  for _, title in ipairs({ "Features", "Requirements", "Installation", "Usage", "Documentation", "Development" }) do
    assert(readme:find("\n## " .. title .. "\n", 1, true), "Missing heading " .. title)
  end
  assert(
    not readme:find("/Users/", 1, true)
      and not readme:find("~/Documents/Github/", 1, true)
      and vim.fn.match(readme, "[一-鿿]") == -1,
    "Use English prose and portable installation examples"
  )
  local setup
  for block in readme:gmatch("\n```lua%s*\n(.-)\n```") do
    local chunk, err = loadstring(block, "README example")
    if not chunk then
      chunk, err = loadstring("return " .. block, "README spec")
    end
    assert(chunk, err)
    if not setup and block:match([[^%s*require%(["'][^"']+["']%)%.setup%(]]) then
      setup = chunk
    end
  end
  local prefix = readme:match("^# ([%w_.-]+)%.nvim\n")
  if prefix then
    local temp = t:tempdir()
    t:chdir(temp)
    help(root, prefix, temp)
    vim.cmd.enew()
    assert(setup, "Missing standalone native setup example")()
    vim.cmd("runtime! plugin/**/*.lua")
  end
end
return M

local M = {}

local colors = { PASS = "1;32", FAIL = "1;31", SKIP = "1;33", heading = "1;36", muted = "2", bold = "1" }

-- Neovim 0.12 print() translates ESC to literal ^[ in headless output.
function M.line(text)
  io.stdout:write(text, "\n")
  io.stdout:flush()
end

local function supports_color(fd)
  if (vim.env.NO_COLOR or "") ~= "" or vim.env.TERM == "dumb" then
    return false
  end
  return vim.env.GITHUB_ACTIONS == "true" or vim.uv.guess_handle(fd) == "tty"
end

function M.style(kind, text, fd)
  if not supports_color(fd or 1) then
    return text
  end
  return ("\27[%sm%s\27[0m"):format(colors[kind], text)
end

local function count(n, label, kind)
  return M.style(tonumber(n) == 0 and "muted" or kind, n .. " " .. label)
end

function M.totals(passed, failed, skipped)
  local text = count(passed, "passed", "PASS") .. ", " .. count(failed, "failed", "FAIL")
  return skipped and text .. ", " .. count(skipped, "skipped", "SKIP") or text
end

-- Decorate the captured text only after the raw log has been saved.
function M.output(text)
  local lines = vim.split(text, "\n", { plain = true })
  for i, line in ipairs(lines) do
    local label = line:match("^(%u%u%u%u) ")
    local passed, failed, skipped = line:match("^(%d+) passed, (%d+) failed, (%d+) skipped$")
    if label and colors[label] then
      lines[i] = M.style(label, label) .. line:sub(5)
    elseif passed then
      lines[i] = M.totals(passed, failed, skipped)
    end
    if line ~= "" then
      lines[i] = "  " .. lines[i]
    end
  end
  return table.concat(lines, "\n")
end

function M.record(status, name, detail)
  local path = vim.g.base_test_results
  if path then
    assert(vim.fn.writefile({ vim.json.encode({ status = status, name = name, detail = detail }) }, path, "a") == 0)
  end
end

function M.read(dir)
  local path = dir .. "/cases.jsonl"
  local cases = {}
  if vim.fn.filereadable(path) == 1 then
    for _, line in ipairs(vim.fn.readfile(path)) do
      table.insert(cases, vim.json.decode(line))
    end
  end
  return cases
end

function M.finish(summary, retain)
  local path = summary.directory
  assert(vim.fn.writefile({ vim.json.encode(summary) }, path .. "/summary.json") == 0)
  M.line(
    ("%s %s. %s %s."):format(
      M.style("bold", "Files:"),
      M.totals(summary.passed, summary.failed),
      M.style("bold", "Tests:"),
      M.totals(summary.tests.passed, summary.tests.failed, summary.tests.skipped)
    )
  )
  if retain or summary.failed > 0 then
    M.line(M.style("heading", "Artifacts:") .. " " .. path)
  else
    vim.fn.delete(path, "rf")
  end
  if summary.failed > 0 then
    error("Test run failed", 0)
  end
  return summary
end
return M

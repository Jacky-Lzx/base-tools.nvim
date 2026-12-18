local M = {}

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
  print(
    ("Files: %d passed, %d failed. Tests: %d passed, %d failed, %d skipped."):format(
      summary.passed,
      summary.failed,
      summary.tests.passed,
      summary.tests.failed,
      summary.tests.skipped
    )
  )
  if retain or summary.failed > 0 then
    print("Artifacts: " .. path)
  else
    vim.fn.delete(path, "rf")
  end
  if summary.failed > 0 then
    error("Test run failed", 0)
  end
  return summary
end
return M

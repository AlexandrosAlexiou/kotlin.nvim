---@mod kotlin.coverage Test coverage (kotlin-lsp v271.4960.0+)
---
--- The VS Code extension's "Run with Coverage":
---
---   intellij.jvm.resolveTestLaunch { …, profile = "coverage" }
---     -> a launch that also carries `coverageData`, the file the run writes
---   intellij.jvm.loadTestCoverage { dataFiles, file }
---     -> { uri, lines: { range, covered, branches, coveredBranches }[], methods }[]
---        for the module of `file` and the modules it depends on
---
--- kotlin.dap runs the launch; this module loads what it measured and shows
--- it: a sign on every line the server counted, the total in a notification
--- and a line per file in the REPL, under the test results. The server counts
--- no executions, only whether a line ran.

local M = {}

local NS = vim.api.nvim_create_namespace("kotlin.coverage")

---@type table<string, table[]> file path -> its lines, of the last run
local files = {}

-- Put the signs of a buffer's file, if the last run measured it.
local function place(bufnr)
  vim.api.nvim_buf_clear_namespace(bufnr, NS, 0, -1)
  local count = vim.api.nvim_buf_line_count(bufnr)
  for _, line in ipairs(files[vim.api.nvim_buf_get_name(bufnr)] or {}) do
    local hl = not line.covered and "KotlinUncovered"
      or (line.coveredBranches or 0) < (line.branches or 0) and "KotlinPartlyCovered"
      or "KotlinCovered"
    -- A file edited since the run can be shorter than its report.
    if line.range.start.line < count then
      vim.api.nvim_buf_set_extmark(bufnr, NS, line.range.start.line, 0, {
        sign_text = "▎",
        sign_hl_group = hl,
        priority = 5,
      })
    end
  end
end

local function place_all()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) then
      place(bufnr)
    end
  end
end

--- Remove the signs.
function M.clear()
  files = {}
  place_all()
end

--- Show the coverage of a run, replacing the one before.
---@param result table[] the answer of intellij.jvm.loadTestCoverage
---@param label string the run's
function M.show(result, label)
  -- Set here rather than at setup: a colorscheme loaded since would have cleared them.
  for name, link in pairs({ KotlinCovered = "Added", KotlinPartlyCovered = "Changed", KotlinUncovered = "Removed" }) do
    vim.api.nvim_set_hl(0, name, { default = true, link = link })
  end
  files = {}
  local covered, total, report = 0, 0, {}
  for _, file in ipairs(result) do
    local path = vim.uri_to_fname(file.uri)
    local lines = type(file.lines) == "table" and file.lines or {}
    files[path] = lines
    local hit = 0
    for _, line in ipairs(lines) do
      hit = hit + (line.covered and 1 or 0)
    end
    covered, total = covered + hit, total + #lines
    if #lines > 0 then
      local percent = math.floor(100 * hit / #lines)
      table.insert(report, ("%4d%%  %d/%d  %s"):format(percent, hit, #lines, vim.fn.fnamemodify(path, ":.")))
    end
  end
  place_all()
  vim.api.nvim_create_autocmd("BufReadPost", {
    group = vim.api.nvim_create_augroup("KotlinCoverage", { clear = true }),
    callback = function(args)
      place(args.buf)
    end,
  })

  if total == 0 then
    vim.notify(("kotlin.nvim: %s: the run measured no line"):format(label), vim.log.levels.WARN)
    return
  end
  table.sort(report) -- the percentage leads each line: the least covered file first
  local summary = ("%s: %d%% of lines covered (%d/%d in %d files)"):format(
    label,
    math.floor(100 * covered / total),
    covered,
    total,
    #report
  )
  local ok, repl = pcall(require, "dap.repl")
  if ok then
    repl.append(summary .. "\n" .. table.concat(report, "\n"))
  end
  vim.notify("kotlin.nvim: " .. summary, vim.log.levels.INFO)
end

--- Load what a finished run measured, show it, and delete the run's data
--- files, as the VS Code client does.
---@param data_files string[] the `coverageData` of the run's launches
---@param uri string a file of the module to report
---@param label string the run's
function M.load(data_files, uri, label)
  require("kotlin.lsp").execute_command({
    command = "intellij.jvm.loadTestCoverage",
    arguments = { { dataFiles = data_files, file = uri } },
  }, function(err, result)
    for _, file in ipairs(data_files) do
      vim.fn.delete(file)
    end
    if err or type(result) ~= "table" then
      vim.notify(
        ("kotlin.nvim: %s: the coverage could not load: %s"):format(label, err and err.message or vim.inspect(result)),
        vim.log.levels.ERROR
      )
      return
    end
    M.show(result, label)
  end)
end

return M

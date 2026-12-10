-- Helper functions for sending code blocks
-- via vim-slime to a tmux REPL pane
-- Supports Quarto/Rmd (```{lang}) and markdown (```lang)

local M = {}

-- Display/data fences that should never be sent to an interactive code REPL.
local NON_CODE_LANGS = {
  bib = true,
  bibtex = true,
  console = true,
  csv = true,
  diff = true,
  dot = true,
  graphviz = true,
  html = true,
  json = true,
  jsonl = true,
  latex = true,
  markdown = true,
  math = true,
  md = true,
  mermaid = true,
  output = true,
  plain = true,
  qmd = true,
  quarto = true,
  tex = true,
  text = true,
  toml = true,
  tsv = true,
  txt = true,
  xml = true,
  yaml = true,
  yml = true,
}

local function fence_lang(line)
  return line:match("^```%{%s*([%w_%-]+)") or line:match("^```([%w_%-]+)")
end

local function is_block_start(line)
  local lang = fence_lang(line)
  return lang ~= nil and not NON_CODE_LANGS[lang:lower()]
end

local function is_any_fence_open(line)
  return fence_lang(line) ~= nil
end

local function is_fence_close(line)
  return line:match("^```%s*$") ~= nil
end

local function find_code_block()
  local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)

  local scan_from = cursor_line
  if is_fence_close(lines[cursor_line] or "") then
    scan_from = cursor_line - 1
  end

  local start_line = nil
  for i = scan_from, 1, -1 do
    if i < cursor_line and is_fence_close(lines[i]) then
      return nil
    elseif is_block_start(lines[i]) then
      start_line = i
      break
    elseif is_any_fence_open(lines[i]) then
      return nil
    end
  end

  if not start_line then
    return nil
  end

  local end_line = nil
  for i = start_line + 1, #lines do
    if is_fence_close(lines[i]) then
      end_line = i
      break
    end
  end

  if not end_line or end_line < cursor_line then
    return nil
  end

  return start_line, end_line
end

function M.get_code_block()
  local start_line, end_line = find_code_block()

  if not start_line then
    vim.notify(
      "No code block found at cursor",
      vim.log.levels.WARN
    )
    return ""
  end

  local lines = vim.api.nvim_buf_get_lines(
    0, start_line, end_line - 1, false
  )
  return table.concat(lines, "\n")
end

function M.get_code_blocks_to_cursor()
  local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local code_blocks = {}
  local state = "outside" -- "outside" | "code" | "skip"
  local current_block = {}

  for i, line in ipairs(lines) do
    if i > cursor_line then break end
    if state == "outside" then
      if is_block_start(line) then
        state = "code"
        current_block = {}
      elseif is_any_fence_open(line) then
        state = "skip"
      end
    elseif is_fence_close(line) then
      if state == "code" and #current_block > 0 then
        table.insert(code_blocks, table.concat(current_block, "\n"))
      end
      state = "outside"
    elseif state == "code" then
      table.insert(current_block, line)
    end
  end

  -- Include partial block if cursor is inside one
  if state == "code" and #current_block > 0 then
    table.insert(code_blocks, table.concat(current_block, "\n"))
  end

  if #code_blocks == 0 then
    vim.notify(
      "No code blocks found before cursor",
      vim.log.levels.WARN
    )
    return ""
  end

  return table.concat(code_blocks, "\n")
end

function M.get_all_code_blocks()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local code_blocks = {}
  local state = "outside"
  local current_block = {}

  for _, line in ipairs(lines) do
    if state == "outside" then
      if is_block_start(line) then
        state = "code"
        current_block = {}
      elseif is_any_fence_open(line) then
        state = "skip"
      end
    elseif is_fence_close(line) then
      if state == "code" and #current_block > 0 then
        table.insert(code_blocks, table.concat(current_block, "\n"))
      end
      state = "outside"
    elseif state == "code" then
      table.insert(current_block, line)
    end
  end

  if #code_blocks == 0 then
    vim.notify(
      "No code blocks found in document",
      vim.log.levels.WARN
    )
    return ""
  end

  return table.concat(code_blocks, "\n")
end

function M.next_block()
  local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  for i = cursor_line + 1, #lines do
    if is_block_start(lines[i]) then
      -- Find the closing fence, land on last code line
      for j = i + 1, #lines do
        if is_fence_close(lines[j]) then
          vim.api.nvim_win_set_cursor(0, { j - 1, 0 })
          return
        end
      end
      -- No closing fence, go to end of file
      vim.api.nvim_win_set_cursor(0, { #lines, 0 })
      return
    end
  end
  vim.notify("No next code block", vim.log.levels.INFO)
end

function M.prev_block()
  local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  -- Search backwards; skip the fence of the block we're
  -- already inside (cursor_line - 2 skips current)
  local start = cursor_line - 2
  if start < 1 then start = 1 end
  for i = start, 1, -1 do
    if is_block_start(lines[i]) then
      vim.api.nvim_win_set_cursor(0, { i + 1, 0 })
      return
    end
  end
  vim.notify("No previous code block", vim.log.levels.INFO)
end

return M

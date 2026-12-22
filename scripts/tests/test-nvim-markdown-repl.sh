#!/bin/bash
# shellcheck disable=SC2015  # pass and bad never fail
# Tests Markdown REPL code-block extraction, project-aware <leader>R* bindings,
# and render-markdown badge-table guard.
# Usage: test-nvim-markdown-repl.sh [path-to-dotfiles-root]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${1:-$(cd "$HERE/../.." && pwd)}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/nvim-md-repl.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
# This checkout's config, not the one ~/.config/nvim links to: nvim finds
# modules on its runtime path before package.path.
mkdir -p "$WORK/config"
ln -s "$ROOT/nvim" "$WORK/config/nvim"
export XDG_CONFIG_HOME="$WORK/config"

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

fail=0
pass() { echo "PASS: $1"; }
bad() { echo "FAIL: $1"; fail=1; }

# ------------------------------------------------ 1. slime/quarto.lua in nvim

cat > "$WORK/test_quarto.lua" <<'EOF'
local root = vim.env.TEST_DOTFILES_ROOT
package.path = root .. "/nvim/lua/?.lua;" .. package.path
local q = require("slime.quarto")

local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(buf)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
  "# Title",
  "",
  "```math",
  "\\begin{aligned}",
  "x &= 1",
  "\\end{aligned}",
  "```",
  "",
  "Prose between math and julia.",
  "",
  "```julia",
  "using ComposableRecurrences",
  "x = 42",
  "```",
  "",
  "Prose between two julia blocks.",
  "",
  "```julia",
  "y = x + 1",
  "```",
})

local results = {}
local function check(name, cond, detail)
  if cond then
    table.insert(results, "PASS: " .. name)
  else
    table.insert(results, "FAIL: " .. name .. (detail and (" (" .. detail .. ")") or ""))
    vim.g.test_failed = 1
  end
end

local all_code = q.get_all_code_blocks()
check("get_all_code_blocks skips ```math fences",
  not all_code:find("aligned", 1, true) and all_code:find("x = 42", 1, true) ~= nil,
  all_code)

vim.api.nvim_win_set_cursor(0, { 13, 0 })
local up_to = q.get_code_blocks_to_cursor()
check("get_code_blocks_to_cursor skips ```math fences",
  not up_to:find("aligned", 1, true) and up_to:find("using ComposableRecurrences", 1, true) ~= nil,
  up_to)

vim.api.nvim_win_set_cursor(0, { 5, 0 })
check("get_code_block returns empty inside ```math fence",
  q.get_code_block() == "")

vim.api.nvim_win_set_cursor(0, { 16, 0 })
local prose_between = q.get_code_block()
check("get_code_block returns empty on prose between two code blocks",
  prose_between == "", prose_between)

vim.api.nvim_win_set_cursor(0, { 11, 0 })
local from_open = q.get_code_block()
vim.api.nvim_win_set_cursor(0, { 12, 0 })
local from_inside = q.get_code_block()
vim.api.nvim_win_set_cursor(0, { 14, 0 })
local from_close = q.get_code_block()
local expected = "using ComposableRecurrences\nx = 42"
check("get_code_block works on opening fence, body, and closing fence",
  from_open == expected and from_inside == expected and from_close == expected,
  string.format("open=%q inside=%q close=%q", from_open, from_inside, from_close))

vim.api.nvim_win_set_cursor(0, { 1, 0 })
q.next_block()
local row_after_next = vim.api.nvim_win_get_cursor(0)[1]
check("next_block skips ```math and lands in first runnable block",
  row_after_next == 13, tostring(row_after_next))

for _, line in ipairs(results) do
  io.stdout:write(line .. "\n")
end
if vim.g.test_failed == 1 then
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
EOF

out="$(TEST_DOTFILES_ROOT="$ROOT" nvim --headless -u NONE -i NONE -l "$WORK/test_quarto.lua" 2>&1)"
rc=$?
printf '%s\n' "$out"
[ "$rc" -eq 0 ] || fail=1

# ------------------------------------------------ 2. slime.lua markdown maps

mkdir -p "$WORK/jlproj" "$WORK/rproj"
touch "$WORK/jlproj/Project.toml" "$WORK/jlproj/README.md"
touch "$WORK/rproj/DESCRIPTION" "$WORK/rproj/README.md"

cat > "$WORK/test_slime_maps.lua" <<'EOF'
local root = vim.env.TEST_DOTFILES_ROOT
vim.g.mapleader = " "
package.path = root .. "/nvim/lua/?.lua;" .. package.path
local spec = dofile(root .. "/nvim/lua/plugins/slime.lua")
spec.init()
spec.config()

local function check(name, cond, detail)
  if cond then
    io.stdout:write("PASS: " .. name .. "\n")
  else
    io.stdout:write("FAIL: " .. name .. (detail and (" (" .. detail .. ")") or "") .. "\n")
    vim.g.map_failed = 1
  end
end

vim.cmd("cd " .. vim.fn.fnameescape(vim.env.TEST_WORK .. "/jlproj"))
vim.cmd("edit README.md")
vim.bo.filetype = "markdown"
local ra = vim.fn.maparg(" RA", "n", false, true)
local ro = vim.fn.maparg(" Ro", "n", false, true)
check("markdown in Julia project binds <leader>RA and <leader>Ro",
  type(ra) == "table" and (ra.desc or ""):find("Pkg.activate", 1, true) ~= nil
    and type(ro) == "table" and (ro.desc or ""):find("MuxDisplay", 1, true) ~= nil,
  string.format("RA=%s Ro=%s", tostring(ra and ra.desc), tostring(ro and ro.desc)))

vim.cmd("cd " .. vim.fn.fnameescape(vim.env.TEST_WORK .. "/rproj"))
vim.cmd("edit README.md")
vim.bo.filetype = "markdown"
local rl_r = vim.fn.maparg(" Rl", "n", false, true)
local ro_r = vim.fn.maparg(" Ro", "n", false, true)
check("markdown in R project binds <leader>Rl (devtools) and <leader>Ro (httpgd)",
  type(rl_r) == "table" and (rl_r.desc or ""):find("load_all", 1, true) ~= nil
    and type(ro_r) == "table" and (ro_r.desc or ""):find("httpgd", 1, true) ~= nil,
  string.format("Rl=%s Ro=%s", tostring(rl_r and rl_r.desc), tostring(ro_r and ro_r.desc)))

if vim.g.map_failed == 1 then
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
EOF

out_maps="$(TEST_DOTFILES_ROOT="$ROOT" TEST_WORK="$WORK" nvim --headless -u NONE -i NONE -l "$WORK/test_slime_maps.lua" 2>&1)"
rc_maps=$?
printf '%s\n' "$out_maps"
[ "$rc_maps" -eq 0 ] || fail=1

# ------------------------------------------------ 3. latex.lua table guard

LATEX_LUA="$ROOT/nvim/lua/plugins/latex.lua"
if nvim --headless -u NONE -i NONE -c "lua assert(loadfile('$LATEX_LUA'))" -c "qa!" 2>/dev/null &&
  grep -q 'render-markdown\.render\.markdown\.table' "$LATEX_LUA" &&
  grep -q 'parse_row' "$LATEX_LUA"; then
  pass "latex.lua parses cleanly and guards render-markdown table.parse_row"
else
  bad "latex.lua missing render-markdown table.parse_row guard"
fi

echo
[ "$fail" = 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit "$fail"

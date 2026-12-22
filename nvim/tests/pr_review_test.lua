-- Headless test for util.pr_review's ordering.
-- Run: nvim --headless -u NONE -l nvim/tests/pr_review_test.lua
local here = debug.getinfo(1, "S").source:sub(2):match("(.*/)")
vim.opt.rtp:prepend(here .. "..")
local rank = require("util.pr_review").rank

local function pr(who, size)
  return {
    author = who and { login = who } or nil,
    additions = size,
    deletions = 0,
    url = (who or "ghost") .. size,
  }
end
local got = {}
for _, p in ipairs(rank({
  pr("dependabot[bot]", 1),
  pr("seabbs-bot", 5),
  pr("a-person", 900),
  pr("seabbs-bot", 2),
  pr(nil, 3),
})) do
  got[#got + 1] = p.url
end
local want = "ghost3 a-person900 seabbs-bot2 seabbs-bot5 dependabot[bot]1"
local ok = table.concat(got, " ") == want
print(ok and "all passed" or ("FAIL " .. table.concat(got, " ")))
os.exit(ok and 0 or 1)

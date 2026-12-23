-- The <leader>v review menu: thin wrappers over octo's own actions, so the
-- same keys work from any window of a review.
local M = {}

local BOTS = { "dependabot", "renovate", "github-actions" }

local function say(text, level)
  vim.notify("review: " .. text, level or vim.log.levels.INFO)
end

--- Start a review of the PR in this buffer, or carry on with the pending one.
--- GitHub allows one pending review per PR, so a plain start fails on return.
function M.begin()
  require("octo.reviews").start_or_resume_review()
end

--- Run one of octo's mapped actions by name, if a review is open.
function M.act(name)
  if not require("octo.reviews").get_current_review() then
    say("no review open here, <leader>vv starts one", vim.log.levels.WARN)
    return
  end
  require("octo.mappings")[name]()
end

--- Let a comment be closed with :q or :wq, not only octo's own q.
--- octo shows a comment in one of the two diff windows, so closing it takes
--- the window too. octo makes a new one, but each file still holds the old
--- window's id, and the next comment fails with "Cannot find diff window".
function M.keep_windows()
  local ok, mod = pcall(require, "octo.reviews.layout")
  local Layout = ok and mod.Layout or {}
  local ensure = Layout.ensure_layout
  if not ensure or not Layout.validate_layout then
    say("octo has changed, so close comments with q, not :q",
      vim.log.levels.WARN)
    return
  end
  function Layout:ensure_layout()
    local whole = self:validate_layout().valid
    ensure(self)
    for _, file in ipairs(self.files) do
      file.left_winid, file.right_winid = self.left_winid, self.right_winid
    end
    local file = self:get_current_file()
    if whole or not (file and file.left_bufid and file.right_bufid) then
      return
    end
    -- The new window starts as a copy of its neighbour: put the diff back.
    vim.api.nvim_win_set_buf(self.left_winid, file.left_bufid)
    vim.api.nvim_win_set_buf(self.right_winid, file.right_bufid)
    pcall(require("octo.reviews.file-entry")._configure_windows,
      self.left_winid, self.right_winid)
    file:show_diff()
  end

  -- Straight away on closing, rather than at the next comment.
  vim.api.nvim_create_autocmd("WinClosed", {
    group = vim.api.nvim_create_augroup("octo_keep_windows", { clear = true }),
    callback = function(ev)
      local win = tonumber(ev.match)
      local layout = require("octo.reviews").get_current_layout()
      if not layout or (win ~= layout.left_winid and win ~= layout.right_winid)
      then
        return
      end
      -- A comment, that is: the diffs have the filetype of their file.
      if vim.bo[vim.api.nvim_win_get_buf(win)].filetype ~= "octo" then
        return
      end
      local other = win == layout.left_winid and layout.right_winid
        or layout.left_winid
      vim.schedule(function()
        -- Gone when the whole review was closed.
        if vim.api.nvim_tabpage_is_valid(layout.tabpage)
          and vim.api.nvim_win_is_valid(other) then
          local at = vim.api.nvim_win_get_cursor(other)
          layout:ensure_layout()
          vim.api.nvim_set_current_win(other)
          pcall(vim.api.nvim_win_set_cursor, other, at)
        end
      end)
    end,
  })
end

--- Mark the file being read as viewed and move to the next unread one.
--- octo's own toggle acts on the file under the panel's cursor instead.
function M.done_with_file()
  local review = require("octo.reviews").get_current_review()
  local file = review and review.layout and review.layout:get_current_file()
  if not file then
    say("no file open in a review", vim.log.levels.WARN)
    return
  end
  if file.viewed_state ~= "VIEWED" then
    file:toggle_viewed()
  end
  review.layout:select_next_unviewed_file()
end

--- Order PRs for reading: people, then seabbs-bot, then other bots, and the
--- smallest first within each, so there is always something quick on top.
function M.rank(prs)
  local function class(pr)
    local who = pr.author and pr.author.login or ""
    for _, bot in ipairs(BOTS) do
      if who:find(bot, 1, true) then
        return 3
      end
    end
    return who == "seabbs-bot" and 2 or 1
  end
  for _, pr in ipairs(prs) do
    pr.class, pr.size = class(pr), pr.additions + pr.deletions
  end
  table.sort(prs, function(a, b)
    if a.class ~= b.class then
      return a.class < b.class
    end
    if a.size ~= b.size then
      return a.size < b.size
    end
    return a.url < b.url
  end)
  return prs
end

local QUERY = [[query {
  search(type: ISSUE, first: 100,
    query: "is:pr is:open archived:false review-requested:seabbs") {
    nodes { ... on PullRequest {
      url number title isDraft additions deletions
      author { login } repository { nameWithOwner }
    } }
  }
}]]

--- Choose from the PRs waiting for your review and open one.
function M.pick()
  local env = require("octo.config").values.gh_env
  env = type(env) == "function" and env() or env or {}
  if not env.GH_TOKEN then
    return -- gh_env has already said what is wrong
  end
  vim.system(
    { "gh", "api", "graphql", "-f", "query=" .. QUERY },
    { text = true, env = env },
    vim.schedule_wrap(function(out)
      local ok, reply = pcall(vim.json.decode, out.stdout or "")
      if out.code ~= 0 or not ok then
        say("could not list PRs: " .. (out.stderr or ""), vim.log.levels.ERROR)
        return
      end
      local prs = vim.tbl_filter(function(pr)
        return not pr.isDraft
      end, reply.data.search.nodes)
      if #prs == 0 then
        say("nothing is waiting for you")
        return
      end
      vim.ui.select(M.rank(prs), {
        prompt = "PRs waiting for you",
        format_item = function(pr)
          return ("%-14.14s %5d lines  %s#%d  %s"):format(
            pr.author and pr.author.login or "?",
            pr.size,
            pr.repository.nameWithOwner,
            pr.number,
            pr.title
          )
        end,
      }, function(pr)
        if pr then
          vim.cmd("edit " .. ("octo://%s/pull/%d"):format(
            pr.repository.nameWithOwner, pr.number))
          vim.cmd("OctoReviewWhenReady")
        end
      end)
    end)
  )
end

return M

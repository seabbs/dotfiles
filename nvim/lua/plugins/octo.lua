return {
  -- Menu names go to which-key rather than in keys as { "<leader>v", "" }.
  -- That form makes a real mapping to nothing, which fires when you pause
  -- and stops the menu from opening.
  {
    "folke/which-key.nvim",
    opts = {
      spec = {
        { "<leader>o", group = "octo" },
        { "<leader>v", group = "review PR", mode = { "n", "x" } },
        { "<leader>oa", group = "actions" },
        { "<leader>oc", group = "comment/create" },
        { "<leader>ot", group = "thread" },
        { "<leader>og", group = "gist" },
      },
    },
  },
  {
  "pwntester/octo.nvim",
  dependencies = {
    "nvim-lua/plenary.nvim",
    "nvim-telescope/telescope.nvim",
    "nvim-tree/nvim-web-devicons",
  },
  config = function()
    require("octo").setup({
      picker = "telescope",
      enable_builtin = true,
      -- Needs `read:project` on the seabbs token (see gh_env below). Without
      -- it, repo-info queries fail with INSUFFICIENT_SCOPES and take issue
      -- and PR creation down with them. To re-grant:
      --   gh auth switch --user seabbs
      --   gh auth refresh -h github.com -s read:project,project
      --   gh auth switch --user seabbs-bot
      default_to_projects_v2 = true,
      default_remote = {"upstream", "origin"},
      default_merge_method = "squash",
      ssh_aliases = {},
      reaction_viewer_hint_icon = "",
      user_icon = " ",
      timeline_marker = "",
      timeline_indent = 2,
      right_bubble_delimiter = "",
      left_bubble_delimiter = "",
      snippet_context_lines = 4,
      gh_env = function()
        local token = vim.trim(
          vim.fn.system("gh auth token --user seabbs")
        )
        -- Say so rather than carrying on. Returning nothing here does not
        -- leave octo unauthenticated, it leaves it acting as whoever gh is
        -- currently logged in as -- usually seabbs-bot on this machine.
        -- That is the shape of every "octo has permission problems" report:
        -- reads work, then a review or an approval fails as the bot, which
        -- cannot review its own PRs and has different scopes.
        if vim.v.shell_error ~= 0 or not token:match("^gh[pousr]_") then
          vim.notify(
            "octo: no seabbs token, so octo would act as whoever gh is "
              .. "logged in as. Fix with: gh auth login --user seabbs",
            vim.log.levels.ERROR
          )
          return {}
        end
        return { GH_TOKEN = token }
      end,
      timeout = 5000,
      ui = {
        use_signcolumn = true,
      },
      issues = {
        order_by = {
          field = "CREATED_AT",
          direction = "DESC"
        }
      },
      pull_requests = {
        order_by = {
          field = "CREATED_AT",
          direction = "DESC"
        },
        always_select_remote_on_create = false
      },
      file_panel = {
        size = 10,
        -- `use_icons` was renamed to `icons`; octo hard-errors on the old
        -- name, which aborts setup() and leaves :Octo undefined entirely.
        icons = true
      },
      mappings = {
        issue = {
          close_issue = { lhs = "<space>ic", desc = "close issue" },
          reopen_issue = { lhs = "<space>io", desc = "reopen issue" },
          list_issues = { lhs = "<space>il", desc = "list open issues on same repo" },
          reload = { lhs = "<C-r>", desc = "reload issue" },
          open_in_browser = { lhs = "<C-b>", desc = "open issue in browser" },
          copy_url = { lhs = "<C-y>", desc = "copy url to system clipboard" },
          add_assignee = { lhs = "<space>aa", desc = "add assignee" },
          remove_assignee = { lhs = "<space>ad", desc = "remove assignee" },
          create_label = { lhs = "<space>lc", desc = "create label" },
          add_label = { lhs = "<space>la", desc = "add label" },
          remove_label = { lhs = "<space>ld", desc = "remove label" },
          goto_issue = { lhs = "<space>gi", desc = "navigate to a local repo issue" },
          add_comment = { lhs = "<space>ca", desc = "add comment" },
          add_reply = { lhs = "<space>cr", desc = "add reply" },
          delete_comment = { lhs = "<space>cd", desc = "delete comment" },
          next_comment = { lhs = "}c", desc = "go to next comment" },
          prev_comment = { lhs = "{c", desc = "go to previous comment" },
          react_hooray = { lhs = "<space>rp", desc = "add/remove 🎉 reaction" },
          react_heart = { lhs = "<space>rh", desc = "add/remove ❤️ reaction" },
          react_eyes = { lhs = "<space>re", desc = "add/remove 👀 reaction" },
          react_thumbs_up = { lhs = "<space>r+", desc = "add/remove 👍 reaction" },
          react_thumbs_down = { lhs = "<space>r-", desc = "add/remove 👎 reaction" },
          react_rocket = { lhs = "<space>rr", desc = "add/remove 🚀 reaction" },
          react_laugh = { lhs = "<space>rl", desc = "add/remove 😄 reaction" },
          react_confused = { lhs = "<space>rc", desc = "add/remove 😕 reaction" },
        },
        pull_request = {
          checkout_pr = { lhs = "<space>po", desc = "checkout PR" },
          merge_pr = { lhs = "<space>pm", desc = "merge commit PR" },
          squash_and_merge_pr = { lhs = "<space>psm", desc = "squash and merge PR" },
          list_commits = { lhs = "<space>pc", desc = "list PR commits" },
          list_changed_files = { lhs = "<space>pf", desc = "list PR changed files" },
          show_pr_diff = { lhs = "<space>pd", desc = "show PR diff" },
          -- Not <space>v...: that is the review menu, and these would win.
          add_reviewer = { lhs = "<space>pr", desc = "add reviewer" },
          remove_reviewer = { lhs = "<space>pR", desc = "remove reviewer request" },
          close_issue = { lhs = "<space>ic", desc = "close PR" },
          reopen_issue = { lhs = "<space>io", desc = "reopen PR" },
          list_issues = { lhs = "<space>il", desc = "list open issues on same repo" },
          reload = { lhs = "<C-r>", desc = "reload PR" },
          open_in_browser = { lhs = "<C-b>", desc = "open PR in browser" },
          copy_url = { lhs = "<C-y>", desc = "copy url to system clipboard" },
          goto_file = { lhs = "gf", desc = "go to file" },
          add_assignee = { lhs = "<space>aa", desc = "add assignee" },
          remove_assignee = { lhs = "<space>ad", desc = "remove assignee" },
          create_label = { lhs = "<space>lc", desc = "create label" },
          add_label = { lhs = "<space>la", desc = "add label" },
          remove_label = { lhs = "<space>ld", desc = "remove label" },
          goto_issue = { lhs = "<space>gi", desc = "navigate to a local repo issue" },
          add_comment = { lhs = "<space>ca", desc = "add comment" },
          add_reply = { lhs = "<space>cr", desc = "add reply" },
          delete_comment = { lhs = "<space>cd", desc = "delete comment" },
          next_comment = { lhs = "}c", desc = "go to next comment" },
          prev_comment = { lhs = "{c", desc = "go to previous comment" },
          react_hooray = { lhs = "<space>rp", desc = "add/remove 🎉 reaction" },
          react_heart = { lhs = "<space>rh", desc = "add/remove ❤️ reaction" },
          react_eyes = { lhs = "<space>re", desc = "add/remove 👀 reaction" },
          react_thumbs_up = { lhs = "<space>r+", desc = "add/remove 👍 reaction" },
          react_thumbs_down = { lhs = "<space>r-", desc = "add/remove 👎 reaction" },
          react_rocket = { lhs = "<space>rr", desc = "add/remove 🚀 reaction" },
          react_laugh = { lhs = "<space>rl", desc = "add/remove 😄 reaction" },
          react_confused = { lhs = "<space>rc", desc = "add/remove 😕 reaction" },
        },
        review_thread = {
          goto_issue = { lhs = "<space>gi", desc = "navigate to a local repo issue" },
          add_comment = { lhs = "<space>ca", desc = "add comment" },
          add_suggestion = { lhs = "<space>sa", desc = "add suggestion" },
          add_reply = { lhs = "<space>cr", desc = "add reply" },
          delete_comment = { lhs = "<space>cd", desc = "delete comment" },
          next_comment = { lhs = "}c", desc = "go to next comment" },
          prev_comment = { lhs = "{c", desc = "go to previous comment" },
          select_next_entry = { lhs = "]q", desc = "move to next changed file" },
          select_prev_entry = { lhs = "[q", desc = "move to previous changed file" },
          close_review_tab = { lhs = "<C-c>", desc = "close review tab" },
          react_hooray = { lhs = "<space>rp", desc = "add/remove 🎉 reaction" },
          react_heart = { lhs = "<space>rh", desc = "add/remove ❤️ reaction" },
          react_eyes = { lhs = "<space>re", desc = "add/remove 👀 reaction" },
          react_thumbs_up = { lhs = "<space>r+", desc = "add/remove 👍 reaction" },
          react_thumbs_down = { lhs = "<space>r-", desc = "add/remove 👎 reaction" },
          react_rocket = { lhs = "<space>rr", desc = "add/remove 🚀 reaction" },
          react_laugh = { lhs = "<space>rl", desc = "add/remove 😄 reaction" },
          react_confused = { lhs = "<space>rc", desc = "add/remove 😕 reaction" },
        },
        submit_win = {
          approve_review = { lhs = "<C-a>", desc = "approve review" },
          -- Not <C-m>: terminals send the same byte for it and Enter, so
          -- Enter in the review summary posted the review.
          -- In insert mode too: there LazyVim has it save the file, which
          -- fails in this window with "Cannot write, 'buftype' is set".
          comment_review = { lhs = "<C-s>", desc = "comment review", mode = { "n", "i" } },
          request_changes = { lhs = "<C-r>", desc = "request changes review" },
          close_review_tab = { lhs = "<C-c>", desc = "close review tab" },
        },
        review_diff = {
          add_review_comment = { lhs = "<space>ca", desc = "add a new review comment" },
          add_review_suggestion = { lhs = "<space>sa", desc = "add a new review suggestion" },
          focus_files = { lhs = "<leader>e", desc = "move focus to changed file panel" },
          toggle_files = { lhs = "<leader>b", desc = "hide/show changed files panel" },
          next_thread = { lhs = "}t", desc = "move to next thread" },
          prev_thread = { lhs = "{t", desc = "move to previous thread" },
          select_next_entry = { lhs = "]q", desc = "move to next changed file" },
          select_prev_entry = { lhs = "[q", desc = "move to previous changed file" },
          close_review_tab = { lhs = "<C-c>", desc = "close review tab" },
          toggle_viewed = { lhs = "<leader><space>", desc = "toggle viewer viewed state" },
          goto_file = { lhs = "gf", desc = "go to file" },
        },
        file_panel = {
          next_entry = { lhs = "j", desc = "move to next changed file" },
          prev_entry = { lhs = "k", desc = "move to previous changed file" },
          select_entry = { lhs = "<cr>", desc = "show selected changed file diffs" },
          refresh_files = { lhs = "R", desc = "refresh changed files panel" },
          focus_files = { lhs = "<leader>e", desc = "move focus to changed file panel" },
          toggle_files = { lhs = "<leader>b", desc = "hide/show changed files panel" },
          select_next_entry = { lhs = "]q", desc = "move to next changed file" },
          select_prev_entry = { lhs = "[q", desc = "move to previous changed file" },
          close_review_tab = { lhs = "<C-c>", desc = "close review tab" },
          toggle_viewed = { lhs = "<leader><space>", desc = "toggle viewer viewed state" },
        }
      }
    })

    require("util.pr_review").keep_windows()

    -- Start a review once the PR buffer has actually loaded. Octo fetches
    -- the PR asynchronously, so `Octo review start` issued straight after
    -- `Octo pr edit` runs against an empty buffer and does nothing. Used by
    -- scripts/octo-review.sh, which gh-dash binds to D.
    vim.api.nvim_create_user_command("OctoReviewWhenReady", function()
      local tries = 0
      local function attempt()
        tries = tries + 1
        -- Ask octo whether the buffer is populated, rather than reading its
        -- name. The name is set the moment the buffer is created, while the
        -- PR itself arrives seconds later, so a name test starts the review
        -- against an empty buffer and octo falls back to the current branch
        -- ("No pr found for current branch").
        local ok, buf = pcall(function()
          return require("octo.utils").get_current_buffer()
        end)
        if ok and buf and buf.node then
          require("util.pr_review").begin()
        elseif tries < 60 then
          vim.defer_fn(attempt, 500)
        else
          vim.notify(
            "octo: PR did not load in 30s, review not started",
            vim.log.levels.WARN
          )
        end
      end
      attempt()
    end, { desc = "Start or resume an Octo review once the PR has loaded" })

    vim.treesitter.language.register("markdown", "octo")
  end,
  cmd = "Octo",
  keys = {
    { "<leader>oi", "<cmd>Octo issue list<CR>", desc = "List issues" },
    { "<leader>oI", "<cmd>Octo issue search<CR>", desc = "Search issues" },
    { "<leader>op", "<cmd>Octo pr list<CR>", desc = "List PRs" },
    { "<leader>oP", "<cmd>Octo pr search<CR>", desc = "Search PRs" },
    { "<leader>or", "<cmd>Octo repo list<CR>", desc = "List repos" },
    { "<leader>oS", "<cmd>Octo search<CR>", desc = "Search" },
    
    -- One menu for reviewing, the same in every review window. Defined here
    -- so that which-key lists it before octo has loaded.
    { "<leader>vl", function() require("util.pr_review").pick() end, desc = "List PRs waiting for me" },
    { "<leader>vv", function() require("util.pr_review").begin() end, desc = "Start or resume review" },
    { "<leader>vn", function() require("util.pr_review").act("select_next_unviewed_entry") end, desc = "Next unread file" },
    { "<leader>vp", function() require("util.pr_review").act("select_prev_entry") end, desc = "Previous file" },
    { "<leader>vx", function() require("util.pr_review").done_with_file() end, desc = "Mark file read, go to next" },
    { "<leader>vc", function() require("util.pr_review").act("add_review_comment") end, desc = "Comment here", mode = { "n", "x" } },
    { "<leader>vs", function() require("util.pr_review").act("add_review_suggestion") end, desc = "Suggest a change", mode = { "n", "x" } },
    { "<leader>vt", function() require("util.pr_review").act("next_thread") end, desc = "Next comment thread" },
    { "<leader>vS", function() require("util.pr_review").act("submit_review") end, desc = "Submit (approve, comment or request changes)" },
    { "<leader>vd", function() require("util.pr_review").act("discard_review") end, desc = "Discard my pending review" },
    { "<leader>vq", function() require("util.pr_review").act("close_review_tab") end, desc = "Close (keeps it pending)" },

    { "<leader>oac", "<cmd>Octo actions<CR>", desc = "Run actions" },
    
    { "<leader>oci", "<cmd>Octo issue create<CR>", desc = "Create issue" },
    { "<leader>ocp", "<cmd>Octo pr create<CR>", desc = "Create PR" },
    
    { "<leader>otr", "<cmd>Octo thread resolve<CR>", desc = "Resolve thread" },
    { "<leader>otu", "<cmd>Octo thread unresolve<CR>", desc = "Unresolve thread" },
    
    { "<leader>ogl", "<cmd>Octo gist list<CR>", desc = "List gists" },
  },
},
}

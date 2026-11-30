-- Claude Code through sidekick.nvim. Claude runs in a tmux split, one
-- session per project directory, so it outlives nvim. <C-.> focuses it,
-- and the usual pane keys move back.
-- Next edit suggestions stay off: suggestions are opt-in here.
--
-- The other direction is scripts/open-in-nvim.sh: Claude opens files in
-- this nvim through the server address published on the tmux pane by
-- nvim/lua/config/autocmds.lua. docs/nvim-claude.md covers both.
local function cli()
  return require("sidekick.cli")
end

-- Every send names claude explicitly. Without a name sidekick asks which
-- tool to use on the first send of a session, which turns a one-key send
-- into a picker.
local function send(msg)
  return function()
    cli().send({ name = "claude", msg = msg })
  end
end

return {
  "folke/sidekick.nvim",
  opts = {
    nes = { enabled = false },
    cli = {
      mux = { enabled = true, backend = "tmux", create = "split" },
      -- Added to sidekick's own library, so <leader>ap still offers
      -- explain, fix, optimize and tests alongside these. Named
      -- standards rather than review because sidekick ships its own
      -- review prompt and a second one here would replace it silently.
      prompts = {
        standards = "Review {this} against the standards in CLAUDE.md.",
        tidy = "Tidy {this} without changing what it does.",
        why = "Why is {this} written this way? Check git history.",
      },
    },
  },
  keys = {
    {
      "<c-.>",
      function()
        cli().focus({ name = "claude" })
      end,
      mode = { "n", "x", "i" },
      desc = "Focus Claude",
    },
    {
      "<leader>aa",
      function()
        cli().toggle({ name = "claude", focus = true })
      end,
      desc = "Toggle Claude",
    },
    {
      "<leader>ad",
      function()
        cli().close({ name = "claude" })
      end,
      desc = "Detach Claude",
    },
    -- {this} is the cursor position in a file buffer, and the visual
    -- selection anywhere else, so one key covers both modes.
    { "<leader>at", send("{this}"), mode = { "n", "x" }, desc = "Send this" },
    { "<leader>av", send("{selection}"), mode = "x", desc = "Send selection" },
    { "<leader>af", send("{file}"), desc = "Send file" },
    { "<leader>al", send("{line}"), desc = "Send line" },
    { "<leader>ax", send("{diagnostics}"), desc = "Send diagnostics" },
    {
      "<leader>aX",
      send("{diagnostics_all}"),
      desc = "Send all diagnostics",
    },
    {
      "<leader>aq",
      send("Fix these failing tests or errors:\n{quickfix}"),
      desc = "Ask Claude to fix the quickfix list",
    },
    {
      "<leader>ap",
      function()
        cli().prompt({ name = "claude" })
      end,
      mode = { "n", "x" },
      desc = "Pick a prompt",
    },
  },
}

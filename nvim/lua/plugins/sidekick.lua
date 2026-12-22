-- AI CLI sidecar through sidekick.nvim. Runs claude or agy in a tmux split,
-- one session per project directory, so it outlives nvim. <C-.> focuses it,
-- and the usual pane keys move back.
-- Next edit suggestions stay off: suggestions are opt-in here.
--
-- The other direction is scripts/open-in-nvim.sh: the agent opens files in
-- this nvim through the server address published on the tmux pane by
-- nvim/lua/config/autocmds.lua. docs/nvim-claude.md covers both.
local function cli()
  return require("sidekick.cli")
end

-- Use an already-attached session in this directory when one was chosen via
-- <leader>as; otherwise default to $AGENT_CLI_DEV_TOOL (or claude) so a
-- one-key send never prompts with a tool picker.
local function active_tool()
  local ok, State = pcall(require, "sidekick.cli.state")
  if ok then
    local attached = State.get({ attached = true, cwd = true })
    if attached[1] and attached[1].tool then
      return attached[1].tool.name
    end
  end
  local env = vim.env.AGENT_CLI_DEV_TOOL
  if env and env ~= "" then
    return env
  end
  return "claude"
end

local function send(msg)
  return function()
    cli().send({ name = active_tool(), msg = msg })
  end
end

local function format_at_locs(text)
  local Text = require("sidekick.text")
  Text.transform(text, function(str)
    return str:find("[^%w/_%.%-]") and ('"' .. str .. '"') or str
  end, "SidekickLocFile")
  local ret = Text.to_string(text)
  ret = ret:gsub("@([^@]-) :L(%d+)%-L(%d+)", "@%1#L%2-%3")
  ret = ret:gsub("@([^@]-) :L(%d+)%:C(%d+)", "@%1#L%2 :C%3")
  return ret
end

return {
  "folke/sidekick.nvim",
  opts = {
    nes = { enabled = false },
    cli = {
      mux = { enabled = true, backend = "tmux", create = "split" },
      tools = {
        agy = {
          cmd = { "agy" },
          is_proc = "\\<agy\\>",
          url = "https://antigravity.google",
          resume = { "--resume" },
          continue = { "--continue" },
          format = format_at_locs,
        },
      },
      -- Added to sidekick's own library, so <leader>ap still offers
      -- explain, fix, optimize and tests alongside these. Named
      -- standards rather than review because sidekick ships its own
      -- review prompt and a second one here would replace it silently.
      prompts = {
        standards = "Review {this} against the standards in CLAUDE.md or GEMINI.md.",
        tidy = "Tidy {this} without changing what it does.",
        why = "Why is {this} written this way? Check git history.",
      },
    },
  },
  keys = {
    {
      "<c-.>",
      function()
        cli().focus({ name = active_tool() })
      end,
      mode = { "n", "x", "i" },
      desc = "Focus AI agent",
    },
    {
      "<leader>aa",
      function()
        cli().toggle({ name = active_tool(), focus = true })
      end,
      desc = "Toggle AI agent",
    },
    {
      "<leader>ad",
      function()
        cli().close({ name = active_tool() })
      end,
      desc = "Detach AI agent",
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
      desc = "Ask agent to fix the quickfix list",
    },
    {
      "<leader>ap",
      function()
        cli().prompt({ name = active_tool() })
      end,
      mode = { "n", "x" },
      desc = "Pick a prompt",
    },
  },
}

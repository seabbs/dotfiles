# Neovim and Claude Code

Claude runs in a tmux pane beside Neovim, not inside it.
One Claude session per project directory, so it outlives nvim.
Nothing is lost when you quit the editor.

Two directions are wired up.
From nvim you send context to Claude.
From Claude you open files back in the nvim you are already using.

## nvim to Claude

[sidekick.nvim](https://github.com/folke/sidekick.nvim) owns this side, configured in `nvim/lua/plugins/sidekick.lua`.

| Key | Mode | Does |
|---|---|---|
| `<leader>aa` | n | Toggle Claude's split and focus it |
| `<C-.>` | n, x, i | Focus Claude from wherever you are |
| `<leader>ad` | n | Detach the session, leaving Claude running |
| `<leader>at` | n, x | Send the cursor position, or the selection |
| `<leader>av` | x | Send the visual selection |
| `<leader>af` | n | Send the current file path |
| `<leader>al` | n | Send the current line |
| `<leader>ax` | n | Send this buffer's diagnostics |
| `<leader>aX` | n | Send every diagnostic in the workspace |
| `<leader>aq` | n | Send the quickfix list as "fix these" |
| `<leader>ap` | n, x | Pick a prompt from the library |
| `<leader>as` | n | Switch to another CLI tool |

`<leader>as` and `<leader>uN` come from LazyVim's sidekick extra rather than from this config.

Reach for `<leader>at` by default.
In a file buffer it sends the cursor position, so Claude opens the file itself rather than reading a pasted fragment.
That holds in visual mode too: it sends the selected range as a location, not the text.
When you want the text itself, use `<leader>av`.

The prompt library behind `<leader>ap` holds sidekick's own entries (explain, fix, optimize, review, tests, document) plus three added here.
`standards` reviews against `CLAUDE.md`, `tidy` rewrites without changing behaviour, and `why` asks why something is written the way it is.

Claude's pane is an ordinary tmux pane.
`<C-h>`, `<C-j>`, `<C-k>` and `<C-l>` move back out of it.

## Claude to nvim

`scripts/open-in-nvim.sh` is the way back.

    open-in-nvim.sh R/model.R:42
    open-in-nvim.sh --split notes.md
    open-in-nvim.sh --no-focus a.R b.R

It opens in the nvim already running in this tmux session.
nvim publishes its server address on its own tmux pane as `@nvim_server` (`nvim/lua/config/autocmds.lua`), and the script reads that back.
`nvim/lua/util/remote_open.lua` then picks an editing window, so a file never lands in a terminal pane or a floating window.

With no nvim running it opens a new tmux split instead.

The `/show-diff` skill is the same idea for a whole change set.
It opens diffview.nvim in a split so you can read what an agent just did without leaving tmux.

## Reviewing a pull request in nvim

Three tools, each for a different job.

**tuicr** for reading a diff.
`scripts/tuicr-review.sh`, bound to `C` in gh-dash.
This is the default for "show me the change".

**octo.nvim** for the review itself.
`scripts/octo-review.sh owner/repo N <path> review` opens the PR in a new tmux window and starts a review once the buffer has loaded.
The window goes in the project's own tmux session, which is started if need be.
A repo you have not cloned under `~/code` opens in the session you are in.
gh-dash binds it to `E` for editing metadata and `D` for review mode.
Starting a review creates a pending review on GitHub immediately, visible only to you until you submit or discard it.
Opening the same PR again resumes it.

The whole route is `prefix G`, `D` on a PR, then the `<leader>v` menu.
Pause after `<leader>v` and which-key lists it.

| Key | What it does |
|---|---|
| `<leader>vx` | mark this file read and go to the next unread one |
| `<leader>vn`, `<leader>vp` | next unread file, previous file |
| `]c`, `[c` | next, previous change in the file |
| `<leader>vc`, `<leader>vs` | comment or suggest here, or on a visual selection (changed lines only) |
| `<leader>vt` | next comment thread |
| `<leader>vS` | submit: then `<C-a>` approves, `<C-s>` comments, `<C-r>` requests changes |
| `<leader>vq` | close and leave it pending; `<leader>vv` carries on |
| `<leader>vd` | discard it |
| `<leader>vl` | pick the next PR without leaving nvim: people first, then smallest |

**diffview.nvim** for local branches, through `/show-diff`.

Octo acts as `seabbs`, not `seabbs-bot`.
It takes its token from `gh auth token --user seabbs` and says so loudly if that fails, because the failure mode is a review silently posted by the wrong account.

The review bot's findings arrive as ordinary PR review threads, so they show up in octo's review mode with everything else.

## What changed from claudecode.nvim

Claude used to run inside nvim as a terminal buffer, and diffs were accepted or rejected in the editor.
Now it runs in tmux and diffs are read in tuicr or diffview.

Gone: `<leader>ac`, `<leader>af` as "focus", `<leader>ar`, `<leader>aC`, `<leader>am`, `<leader>ab`, and the in-editor diff accept and deny.

Watch out for `<leader>aa`.
It used to accept a diff.
It now toggles Claude.

## Starting a project

`tmuxinator start project <name> <path>` gives nvim on the left, an agent pane top right, and a Julia or R REPL below it.

That agent pane is a Claude you drive by hand.
sidekick's keys talk to a Claude it starts itself, which is a different session in a different pane.
To keep one Claude per project, leave the tmuxinator pane for a shell and start Claude with `<leader>aa` from nvim.

## Using Antigravity (`agy`) instead of Claude

`sidekick.nvim` also registers `agy` as a CLI tool.
By default its keys target `$AGENT_CLI_DEV_TOOL` (falling back to `claude`), or whichever tool is currently attached in the project directory after picking one with `<leader>as`.
Starting a session with `aproj`, setting `AGENT_CLI_DEV_TOOL=agy`, or switching via `<leader>as` routes `<leader>aa`, `<C-.>`, `<leader>at`, `<leader>ap`, and `<leader>ka` to `agy`, while `open-in-nvim` works identically in reverse.

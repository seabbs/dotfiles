# dotfiles

Personal development environment configuration.

## Quick start

Mac:

```bash
bash mac/setup.sh
```

Remote Linux machine (via SSH):

```bash
bash remote/setup.sh
```

Symlinks only (if tools are already installed):

```bash
bash scripts/link.sh
```

Upgrade the tuicr review TUI to the latest release:

```bash
bash scripts/install-tuicr.sh --update
```

Setup calls the same script without `--update`, which installs or repairs but
deliberately leaves an existing install alone.

## Structure

| Directory | Purpose |
|---|---|
| `.gemini/` | Gemini CLI and Antigravity (`agy`) global rules, hooks, skills, and MCP config |
| `aerospace/` | AeroSpace tiling window manager configuration |
| `bat/` | Bat (syntax-highlighted cat) configuration |
| `brew/` | Homebrew installation |
| `claude/` | Claude Code config (submodule: [seabbs/claude](https://github.com/seabbs/claude)) |
| `cli/` | CLI tools (gh, docker, claude-code, etc.) |
| `docs/` | Longer notes: [Neovim and Claude Code](docs/nvim-claude.md) |
| `gh/` | GitHub CLI and gh-dash configuration |
| `git/` | Git config (delta, gitignore) |
| `ghostty/` | Ghostty terminal configuration |
| `jobs/` | Scheduled jobs (launchd on Mac, cron on Linux) |
| `jj/` | Jujutsu (colocated-git VCS) configuration |
| `julia/` | Julia via juliaup, startup config |
| `mac/` | Mac-specific setup and GUI apps |
| `nvim/` | Neovim config (LazyVim-based) |
| `pi/` | Pi coding agent config (settings, AGENTS.md, agents, guardrails) |
| `python/` | Python, uv |
| `qmd/` | QMD (tobilu/qmd) on-device markdown/docs search config |
| `R/` | R, radian, packages, .Rprofile |
| `remote/` | Remote Linux machine setup |
| `scripts/` | Shared scripts (symlinks, repo sync, Julia maintenance) |
| `shell/` | Zsh config and aliases |
| `tmux/` | Tmux configuration |
| `tmuxinator/` | Tmuxinator project templates |
| `tuicr/` | tuicr code review TUI configuration |
| `tv/` | Television fuzzy finder config and custom cable channels |

## Symlinks

`scripts/link.sh` manages all symlinks.
It runs automatically during setup, or can be run standalone.

| Source | Target |
|---|---|
| `shell/.zshrc` | `~/.zshrc` |
| `shell/ai-cli-aliases.zsh` | `~/.config/zsh/ai-cli-aliases.zsh` |
| `shell/qmd.zsh` | `~/.config/zsh/qmd.zsh` |
| `nvim/` | `~/.config/nvim` |
| `tmux/tmux.conf` | `~/.tmux.conf` |
| `tmuxinator/project.yml` | `~/.config/tmuxinator/project.yml` |
| `R/.Rprofile` | `~/.Rprofile` |
| `julia/startup.jl` | `~/.julia/config/startup.jl` |
| `qmd/index.yml` | `~/.config/qmd/index.yml` |
| `git/ignore` | `~/.config/git/ignore` |
| `git/config` | `~/.config/git/config` |
| `jj/config.toml` | `~/.config/jj/config.toml` |
| `tuicr/config.toml` | `~/.config/tuicr/config.toml` |
| `aerospace/aerospace.toml` | `~/.config/aerospace/aerospace.toml` |
| `bat/config` | `~/.config/bat/config` |
| `gh/config.yml` | `~/.config/gh/config.yml` |
| `ghostty/config` | `~/.config/ghostty/config` |
| `gh/dash.yml` | `~/.config/gh-dash/config.yml` |
| `.gemini/GEMINI.md` | `~/.gemini/GEMINI.md` |
| `.gemini/settings.json` | `~/.gemini/settings.json` |
| `.gemini/config/hooks.json` | `~/.gemini/config/hooks.json` |
| `.gemini/config/skills.json` | `~/.gemini/config/skills.json` |
| `.gemini/config/mcp_config.json` | `~/.gemini/config/mcp_config.json` |
| `.gemini/config/skills` | `~/.gemini/config/skills` |
| `tv/config.toml` | `~/.config/television/config.toml` |
| `tv/cable/all-files.toml` | `~/.config/television/cable/all-files.toml` |
| `claude/CLAUDE.md` | `~/.claude/CLAUDE.md` |
| `claude/settings.json` | `~/.claude/settings.json` |
| `claude/commands/` | `~/.claude/commands` |
| `pi/settings.json` | `~/.pi/agent/settings.json` |
| `pi/AGENTS.md` | `~/.pi/agent/AGENTS.md` |
| `pi/agents` | `~/.pi/agent/agents` |
| `pi/web-search.json` | `~/.pi/web-search.json` |

## Scheduled jobs

Jobs are installed by `jobs/setup.sh` (runs automatically during setup).
On macOS, plists are generated at install time (no hardcoded paths in the repo).
On Linux, user crontab entries are created.

| Job | Schedule | Purpose |
|---|---|---|
| `sync-repos` | Daily 07:00 | Fetch and fast-forward all repos under `~/code`, and update clean submodules |
| `julia-maintenance` | Daily 06:30 | Update Julia via juliaup, precompile active projects |
| `update-claude-plugins` | Daily 07:15 | Update Claude Code plugins from marketplaces |

Check status with `job-status` (alias available after sourcing `.zshrc`).

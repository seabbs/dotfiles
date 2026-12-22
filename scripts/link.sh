#!/bin/bash
# Create symlinks from dotfiles repo to their expected locations.
# Safe to re-run: uses ln -sf to overwrite existing links.

DOTFILES="$(cd "$(dirname "$0")/.." && pwd)"

link() {
  local src="$DOTFILES/$1"
  local dst="$2"
  mkdir -p "$(dirname "$dst")"
  ln -sfn "$src" "$dst"
  echo "  $dst -> $src"
}

echo "Linking dotfiles from $DOTFILES"

# Clean filter that pins pi's auto-written lastChangelogVersion so its
# routine version bumps to pi/settings.json don't show as diffs.
git -C "$DOTFILES" config filter.pi-settings-noise.clean \
  "$DOTFILES/scripts/git-filters/strip-pi-changelog-version.sh"

# Clean filter that strips this machine's literal $HOME out of
# shell/.zshrc before it reaches git (juliaup writes it in literally).
git -C "$DOTFILES" config filter.zshrc-no-home-path.clean \
  "$DOTFILES/scripts/git-filters/strip-home-path.sh"

# Shell
link "shell/.zshrc"              "$HOME/.zshrc"
link "shell/ai-cli-aliases.zsh"  "$HOME/.config/zsh/ai-cli-aliases.zsh"
link "shell/taskwarrior.zsh"     "$HOME/.config/zsh/taskwarrior.zsh"
link "shell/qmd.zsh"             "$HOME/.config/zsh/qmd.zsh"

# Neovim
link "nvim"                      "$HOME/.config/nvim"

# Tmux
link "tmux/tmux.conf"            "$HOME/.tmux.conf"

# Tmuxinator
link "tmuxinator/project.yml"    "$HOME/.config/tmuxinator/project.yml"

# R
link "R/.Rprofile"               "$HOME/.Rprofile"

# Julia
link "julia/startup.jl"          "$HOME/.julia/config/startup.jl"

# QMD (tobilu/qmd) — on-device markdown/docs search
link "qmd/index.yml"             "$HOME/.config/qmd/index.yml"

# Git
link "git/ignore"                "$HOME/.config/git/ignore"
link "git/config"                "$HOME/.config/git/config"

# jj (Jujutsu) and tuicr (code review TUI)
link "jj/config.toml"            "$HOME/.config/jj/config.toml"
link "tuicr/config.toml"         "$HOME/.config/tuicr/config.toml"

# Ghostty
link "ghostty/config"            "$HOME/.config/ghostty/config"

# AeroSpace
link "aerospace/aerospace.toml"  "$HOME/.config/aerospace/aerospace.toml"

# Bat
link "bat/config"                "$HOME/.config/bat/config"

# GitHub CLI
link "gh/config.yml"             "$HOME/.config/gh/config.yml"
link "gh/dash.yml"               "$HOME/.config/gh-dash/config.yml"

# Antigravity (agy) — tracked under antigravity/ in dotfiles and linked into
# ~/.gemini/ where the agy binary discovers its global rules and config.
# Skills are linked individually so ~/.gemini/config/skills can also hold
# locally installed skills without nesting a directory symlink.
link "antigravity/GEMINI.md"              "$HOME/.gemini/GEMINI.md"
link "antigravity/config/hooks.json"      "$HOME/.gemini/config/hooks.json"
link "antigravity/config/skills.json"     "$HOME/.gemini/config/skills.json"
link "antigravity/config/mcp_config.json" "$HOME/.gemini/config/mcp_config.json"
for skill_dir in "$DOTFILES"/antigravity/config/skills/*; do
  [ -d "$skill_dir" ] || continue
  skill_name="$(basename "$skill_dir")"
  link "antigravity/config/skills/$skill_name" \
    "$HOME/.gemini/config/skills/$skill_name"
done
for stale in "$HOME/.gemini/settings.json" "$HOME/.gemini/commands" \
  "$HOME/.gemini/skills"; do
  [ -L "$stale" ] && rm -f "$stale"
done

# Television (stock cable channels managed by tv update-channels)
link "tv/config.toml"               "$HOME/.config/television/config.toml"
link "tv/cable/all-files.toml"      "$HOME/.config/television/cable/all-files.toml"
link "tv/cable/pdf-files.toml"      "$HOME/.config/television/cable/pdf-files.toml"

# Taskwarrior (binary is keg-only; `task` on PATH stays go-task)
link "task/taskrc"               "$HOME/.config/task/taskrc"
if command -v brew >/dev/null 2>&1 && brew list task >/dev/null 2>&1; then
  # Shim so tools shelling out to `task` (e.g. taskwarrior-tui) hit Taskwarrior
  mkdir -p "$HOME/.local/share/tw-shim"
  ln -sfn "$(brew --prefix task)/bin/task" "$HOME/.local/share/tw-shim/task"
  echo "  $HOME/.local/share/tw-shim/task -> $(brew --prefix task)/bin/task"
  # Make sure go-task keeps ownership of the `task` command
  if brew list go-task >/dev/null 2>&1 &&
     ! readlink "$(brew --prefix)/bin/task" 2>/dev/null | grep -q '/go-task/'; then
    brew unlink task >/dev/null 2>&1 || true
    brew link --overwrite go-task >/dev/null 2>&1 || true
    echo "  restored go-task as 'task'"
  fi
fi

# macOS-specific config (ImageMagick SVG font map and launchd agents)
if [ "$(uname -s)" = "Darwin" ]; then
  link "mac/ImageMagick-type.xml" "$HOME/.config/ImageMagick/type.xml"
  for plist in "$DOTFILES"/launchd/*.plist; do
    [ -f "$plist" ] || continue
    link "launchd/$(basename "$plist")" \
      "$HOME/Library/LaunchAgents/$(basename "$plist")"
  done
fi

# Stale REPL reaper, so it can be run by hand as `repl-gc`
link "scripts/repl-gc.sh"       "$HOME/.local/bin/repl-gc"

# Open files in the running nvim, for agents and by hand, as `open-in-nvim`
link "scripts/open-in-nvim.sh"  "$HOME/.local/bin/open-in-nvim"

# Claude Code (delegates to submodule's own link script)
"$DOTFILES/claude/link.sh"

# Pi coding agent
link "pi/settings.json"          "$HOME/.pi/agent/settings.json"
link "pi/AGENTS.md"             "$HOME/.pi/agent/AGENTS.md"
link "pi/agents"                "$HOME/.pi/agent/agents"
link "pi/prompts"               "$HOME/.pi/agent/prompts"
link "pi/web-search.json"       "$HOME/.pi/web-search.json"
link "pi-sandbox-dev"            "$HOME/.pi/agent/extensions/pi-sandbox-dev"

echo "Done."

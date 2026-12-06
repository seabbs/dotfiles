#!/bin/bash

if [[ "$(uname)" == "Darwin" ]]; then
  brew install --cask docker
else
  brew install docker
fi
brew install pre-commit
brew install gh
brew install azure-cli
brew install pandoc
brew install mosh
# flock isn't part of macOS by default (Linux ships it via util-linux); the
# cron job scripts rely on it for overlap protection.
brew install flock
# Ensure brew's node provides npm before global installs (a fresh Linux box
# has no usable system node, and system npm would need sudo).
brew install node
npm install -g @anthropic-ai/claude-code
brew install act
brew install glow
brew install git-delta
brew install jj    # Jujutsu — colocated-git VCS for incremental review
# tuicr — code review TUI with vim keybindings (git/jj/hg aware). Not a plain
# `brew install`: the tap's Linux binary needs a newer glibc than Ubuntu 22.04
# has, so the script falls back to a source build there, which needs cargo.
[[ "$(uname)" == "Darwin" ]] || brew install rust
"$(dirname "$0")/../scripts/install-tuicr.sh"
# The tuicr Claude Code skill is not shipped with the binary; fetch it.
"$(dirname "$0")/../scripts/install-tuicr-skill.sh"
brew install bat
# chafa — image viewer used as MuxDisplay's `imgcat` so Julia plots render
# in a tmux pane (nvim <leader>Ro). Speaks the Kitty graphics protocol that
# Ghostty supports, and handles tmux passthrough itself.
brew install chafa
brew install hyperfine
brew install direnv

# QMD (tobilu/qmd) — on-device hybrid search engine for markdown/docs.
# Requires Homebrew sqlite for its FTS5 + sqlite-vec extensions on macOS.
# --allow-scripts lets better-sqlite3, node-llama-cpp and tree-sitter grammars
# compile their native addons; without it npm 10+ silently skips them and
# qmd fails at runtime.
brew install sqlite
npm install -g @tobilu/qmd \
  --allow-scripts=better-sqlite3,node-llama-cpp,tree-sitter-go,tree-sitter-python,tree-sitter-rust,tree-sitter-typescript,tree-sitter-javascript

# human-review — visual HTML/Markdown/localhost review skill. A global
# install (not npx) so the skill's SKILL.md records a plain `human-review`
# invocation instead of a slower npx re-resolve on every call. Binds to
# 127.0.0.1 only; HUMAN_REVIEW_PORT is fixed in shell/.zshrc so an SSH
# LocalForward to archie's Host block in ~/.ssh/config can reach it.
npm install -g human-review
human-review setup --global

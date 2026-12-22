#!/usr/bin/env bash
# Open a GitHub PR in octo.nvim from gh-dash.
# Usage: octo-review.sh <owner/repo> <pr-number> [repo-path] [review]
#
# With "review" as the fourth argument it goes straight into octo's review
# mode -- the changed-files panel and the diff, ready for inline comments --
# instead of stopping at the PR buffer. Starting a review creates a PENDING
# review on GitHub straight away, which only you can see until you submit it
# or throw it away with `Octo review discard`.
#
# Companion to tuicr-review.sh, not a replacement: tuicr (C) is for reading
# the diff, octo (E) is for editing PR metadata and threading comments.
#
# octo resolves the forge repo from the git remote of the directory nvim
# starts in, so it needs a clone. gh-dash passes {{.RepoPath}} from its
# repoPaths mapping, which is empty for repos outside the mapped orgs; those
# fall back to a cached clone. The cache is shared with tuicr-review.sh so a
# repo is only ever cloned once.
#
# Unlike tuicr, this opens a tmux window rather than taking over the gh-dash
# popup: an editor session should outlive the popup it was launched from, and
# quitting nvim should not drop you back into the dash mid-edit. The window
# goes in the project's own session.
set -euo pipefail

REPO="${1:-}"
PR="${2:-}"
REPO_PATH="${3:-}"
MODE="${4:-edit}"
CACHE_DIR="$HOME/.cache/tuicr-review"

if [ -z "$REPO" ] || [ -z "$PR" ]; then
  echo "Usage: octo-review.sh <owner/repo> <pr-number> [repo-path]" >&2
  exit 1
fi

# Expand a leading ~ that gh-dash's repoPaths mapping passes through literally.
REPO_PATH="${REPO_PATH/#\~/$HOME}"

if [ -n "$REPO_PATH" ] && [ -d "$REPO_PATH/.git" ]; then
  target="$REPO_PATH"
  local_checkout=true
else
  local_checkout=false
  target="$CACHE_DIR/$REPO"
  if [ ! -d "$target/.git" ]; then
    echo "No local checkout for $REPO; cloning to $target..."
    mkdir -p "$(dirname "$target")"
    gh repo clone "$REPO" "$target" -- --filter=blob:none
  fi
fi

# No -c ":silent": a failing Octo command should say so rather than leave an
# empty buffer. octo picks up GH_TOKEN itself via the gh_env in its config.
#
# OctoReviewWhenReady rather than a second -c 'Octo review start': octo
# fetches the PR asynchronously, so a review started in the same breath runs
# against an empty buffer and does nothing. The command waits for the buffer
# and is defined in nvim/lua/plugins/octo.lua.
name="octo-$PR"
cmds=(-c "Octo pr edit $PR")
if [ "$MODE" = "review" ]; then
  cmds+=(-c "OctoReviewWhenReady")
  name="review-$PR"
fi

if [ -n "${TMUX:-}" ]; then
  # tmux takes one command string, so the args are quoted back into one.
  # printf %q rather than ${cmds[*]@Q}: @Q wants bash 4.4, and this file
  # starts with `env bash`, so a PATH that finds macOS's /bin/bash 3.2
  # first would turn that into a syntax error.
  quoted=""
  for arg in "${cmds[@]}"; do
    quoted="$quoted $(printf '%q' "$arg")"
  done
  # The project's own session, named as prsesh and the sessionizer name it
  # (tmux turns '.' into '_'), started if need be. A repo that is only a
  # cached clone is not a project here, so it opens in the session you are in.
  session=$(printf '%s' "${REPO##*/}" | sed 's/[^a-zA-Z0-9_-]/_/g')
  if $local_checkout && ! tmux has-session -t "=$session" 2>/dev/null; then
    tmuxinator start project "$session" "$target" --no-attach >/dev/null \
      || echo "Could not start a session for $REPO, opening here." >&2
  fi
  if tmux has-session -t "=$session" 2>/dev/null; then
    open=$(tmux list-windows -t "=$session" \
      -F '#{window_index} #{window_name}' \
      | awk -v n="$name" '$2 == n && !i { i = $1 } END { print i }')
    if [ -n "$open" ]; then
      tmux select-window -t "=$session:$open"
    else
      tmux new-window -t "=$session:" -c "$target" -n "$name" "nvim$quoted"
    fi
    # GHD_CLIENT is the client behind the gh-dash popup.
    tmux switch-client ${GHD_CLIENT:+-c "$GHD_CLIENT"} -t "=$session"
  else
    tmux new-window -c "$target" -n "$name" "nvim$quoted"
  fi
  # The window opens behind the gh-dash popup, so close the popup to show it.
  if [ -n "${GHD_CLIENT:-}" ]; then
    tmux display-popup -C -c "$GHD_CLIENT"
  fi
else
  cd "$target"
  exec nvim "${cmds[@]}"
fi

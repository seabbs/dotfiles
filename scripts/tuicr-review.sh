#!/usr/bin/env bash
# Review a GitHub PR in tuicr, from gh-dash or a shell.
# Usage: tuicr-review.sh <owner/repo> <pr-number> [repo-path]
#
# tuicr resolves the forge repo from the checkout it runs in, so it needs a
# clone. gh-dash passes {{.RepoPath}} from its repoPaths mapping; without one,
# repo-path.sh finds the clone or makes it in the folder it belongs in.
#
# gh-dash hands the terminal to this command, so tuicr takes over the gh-dash
# popup and hands it back on quit. Do not open a tmux popup here: tmux allows
# only one popup per client and gh-dash is already running in one.
set -euo pipefail

REPO="${1:-}"
PR="${2:-}"
REPO_PATH="${3:-}"
HERE="$(cd "$(dirname "$0")" && pwd)"

if [ -z "$REPO" ] || [ -z "$PR" ]; then
  echo "Usage: tuicr-review.sh <owner/repo> <pr-number> [repo-path]" >&2
  exit 1
fi

if ! command -v tuicr >/dev/null 2>&1; then
  echo "tuicr is not installed. Run cli/setup.sh." >&2
  exit 1
fi

# Expand a leading ~ that gh-dash's repoPaths mapping passes through literally.
REPO_PATH="${REPO_PATH/#\~/$HOME}"

if [ -n "$REPO_PATH" ] && [ -d "$REPO_PATH/.git" ]; then
  target="$REPO_PATH"
else
  target="$("$HERE/repo-path.sh" "$REPO")" || exit 1
fi

# tuicr shells out to $EDITOR for `:edit`, and to gh for `:submit`. The popup
# runs a non-interactive shell that never sources .zshrc, so set EDITOR here.
export EDITOR="${EDITOR:-nvim}"
cd "$target"
exec tuicr pr "$PR"

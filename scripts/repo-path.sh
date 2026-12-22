#!/usr/bin/env bash
# Print where a GitHub repo lives on this machine, cloning it if it does not.
# Usage: repo-path.sh <owner/repo>
#
# Same layout as the session picker: ~/code/<owner>/<repo> when there is a
# folder for that owner, else ~/code/external/<repo>. Progress goes to stderr
# so the caller can capture the path.
set -uo pipefail

REPO="${1:-}"
CODE_DIR="${CODE_DIR:-$HOME/code}"
case "$REPO" in
  */*/*|/*|*/|*..*) echo "not an owner/repo: $REPO" >&2; exit 1 ;;
  */*) ;;
  *) echo "Usage: repo-path.sh <owner/repo>" >&2; exit 1 ;;
esac
owner="${REPO%%/*}"
name="${REPO##*/}"
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# Is $1 a clone of this repo, going by its origin?
is_repo() {
  local url
  [ -e "$1/.git" ] || return 1
  url=$(git -C "$1" remote get-url origin 2>/dev/null) || return 1
  url="${url%.git}"
  case "$(lower "$url")" in
    *github.com[:/]"$(lower "$REPO")") return 0 ;;
  esac
  return 1
}

org=external
for d in "$CODE_DIR"/*/; do
  d="$(basename "$d")"
  [ "$(lower "$d")" = "$(lower "$owner")" ] && org="$d"
done

# In the owner's folder the path is enough: a renamed or forked origin still
# belongs there. external/ mixes owners, so there the origin has to match.
dest="$CODE_DIR/$org/$name"
if [ "$org" != external ] && [ -e "$dest/.git" ]; then
  printf '%s\n' "$dest"; exit 0
fi
for d in "$CODE_DIR/external/$name" "$CODE_DIR/external/$owner-$name"; do
  is_repo "$d" && { printf '%s\n' "$d"; exit 0; }
done
# Another owner's repo of the same name is already there.
[ -e "$dest" ] && dest="$CODE_DIR/external/$owner-$name"
if [ -e "$dest" ]; then
  echo "$dest is in the way and is not a clone of $REPO" >&2
  exit 1
fi

echo "Cloning $REPO to $dest" >&2
mkdir -p "$(dirname "$dest")"
if ! gh repo clone "$REPO" "$dest" >&2; then
  # Seen after the popup this ran in has closed.
  [ -n "${TMUX:-}" ] && tmux display-message "could not clone $REPO"
  echo "could not clone $REPO" >&2
  exit 1
fi
printf '%s\n' "$dest"

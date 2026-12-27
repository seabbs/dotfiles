#!/usr/bin/env bash
# Launches gh dash from the mac (mac's gh auth), scoped to whichever repo is
# actually on screen. In a hub session the invoking pane is the mosh gateway,
# whose own cwd is fixed at wherever the gateway was first opened (usually
# dotfiles) and has nothing to do with the archie repo being viewed. Resolve
# archie's real current pane path over ssh instead, and translate it back to
# the equivalent ~/code/<org>/<repo> path on the mac (same layout on both
# hosts) so gh-dash's smartFilteringAtLaunch scopes to the right repo.
#
# gh-dash.sh DIR skips all that and opens on DIR: what the ghdash shorthand
# uses, in or out of tmux. A DIR that is not a repo shows everything.
#
# gh-dash.sh --repo [OWNER/REPO [issues]] is one repo, cloned or not: what f
# and F in the dashboard use. Without a name it asks, from the session
# picker's list. With "issues" it opens on those, not the PRs.
set -uo pipefail

pick=""
if [ "${1:-}" = --repo ]; then
  pick="${2:-}"
  if [ -z "$pick" ]; then
    pick=$(sed 's/^\[gh\] //' "$HOME/.cache/sessionizer/github-repos" \
      2>/dev/null | fzf --layout reverse --border --border-label ' repo ' \
      --prompt '  ' --print-query --header \
      'Type part of a name, or a whole owner/repo' | tail -1)
  fi
  [ -n "$pick" ] || exit 0
  if ! [[ "$pick" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]]; then
    echo "not an owner/repo: $pick" >&2
    exit 2
  fi
  dir="$HOME"
elif [ -n "${1:-}" ]; then
  dir="$1"
else
  GHD_CLIENT=$(tmux display-message -p '#{client_tty}')
  export GHD_CLIENT

  hub=$(tmux display-message -p '#{@hub}')
  session=$(tmux display-message -p '#{session_name}')
  dir="$HOME"

  if [ "$hub" = "1" ]; then
    # ConnectTimeout only bounds the SSH handshake, not command execution --
    # on an overloaded hub the remote tmux query itself can take 30s+ even
    # once connected. Bound the whole wait with `read -t` (no `timeout`
    # binary on macOS by default) so a slow hub degrades to the $HOME
    # fallback quickly and predictably instead of hanging the popup.
    remote_path=""
    IFS= read -r -t 5 remote_path < <(
      ssh -o ConnectTimeout=3 -o BatchMode=yes "$session" '
        c=$(tmux list-clients -F "#{client_activity} #{client_name}" 2>/dev/null \
          | sort -rn | head -1 | cut -d" " -f2-)
        [ -n "$c" ] && tmux display-message -c "$c" -p "#{pane_current_path}"
      ' 2>/dev/null
    )
    rel="${remote_path#*/code/}"
    if [ -n "$remote_path" ] && [ "$rel" != "$remote_path" ] \
        && [ -d "$HOME/code/$rel" ]; then
      dir="$HOME/code/$rel"
    fi
  else
    dir=$(tmux display-message -p '#{pane_current_path}')
  fi
fi

cd "$dir" 2>/dev/null || cd "$HOME"

# Scopes the "talking to you" list (T) to this repo, as the tabs are.
url=$(git remote get-url origin 2>/dev/null)
case "$url" in
  *github.com*)
    url="${url%.git}"; url="${url#*github.com}"
    export GHD_REPO="${url#[:/]}" ;;
esac
[ -z "$pick" ] || export GHD_REPO="$pick"

GH_TOKEN=$(gh auth token --user seabbs)
export GH_TOKEN

# gh-dash adds the repo to each tab by itself, but GitHub reads a repo next to
# orgs as "any of these". So for one repo, take the orgs off From Others.
cfg="${GH_DASH_CONFIG:-$HOME/.config/gh-dash/config.yml}"
if [ -n "${GHD_REPO:-}" ] && [ -r "$cfg" ]; then
  one="${XDG_CACHE_HOME:-$HOME/.cache}/gh-dash-repo.yml"
  # A picked repo has no folder for gh-dash to read it from, so name it.
  if sed -E -e '/^ *filters:/s/ (user|org):[^ ]+//g' \
    ${pick:+-e "/^ *filters:/{s/\"\"//;s|\$| repo:$pick|;}"} \
    ${3:+-e "s/^( *view:) prs$/\1 $3/"} \
    "$cfg" > "$one.$$" \
    && mv "$one.$$" "$one"; then
    exec gh dash --config "$one"
  fi
fi
exec gh dash

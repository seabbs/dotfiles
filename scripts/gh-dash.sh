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
set -uo pipefail

if [ -n "${1:-}" ]; then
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

GH_TOKEN=$(gh auth token --user seabbs)
export GH_TOKEN

# For one repo, open on All: Review is often empty there, and what is going on
# is the question. gh-dash always opens on the first section, so give it the
# same config with All moved to the front.
cfg="${GH_DASH_CONFIG:-$HOME/.config/gh-dash/config.yml}"
if [ -n "${GHD_REPO:-}" ] && [ -r "$cfg" ]; then
  one="${XDG_CACHE_HOME:-$HOME/.cache}/gh-dash-repo.yml"
  if awk '
      function flush(  i) {
        printf "%s", first
        for (i = 1; i <= n; i++) printf "%s", block[i]
        split("", block); first = ""; n = 0; all = 0
      }
      /^[a-zA-Z]/ { flush(); sec = /^(prSections|issuesSections):/ }
      sec && /^ *- title:/ { all = ($3 == "All"); if (!all) n++ }
      sec && all { first = first $0 "\n"; next }
      sec && n { block[n] = block[n] $0 "\n"; next }
      { print }
      END { flush() }' "$cfg" > "$one.$$" && mv "$one.$$" "$one"; then
    exec gh dash --config "$one"
  fi
fi
exec gh dash

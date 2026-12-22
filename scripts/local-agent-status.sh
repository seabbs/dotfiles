#!/bin/bash
# Local agent monitor with a host label (home on the mac, archie on archie),
# so it is clearly distinguishable from the remote segment in the status bar,
# and how busy the machine is.
s=$("$HOME/code/seabbs/dotfiles/scripts/agent-sessions.sh" --status 2>/dev/null)
label=home
[ "$(hostname -s)" = "archie" ] && label=archie
printf '#[fg=#a6da95]%s#[default] %s %s' "$label" \
  "$("$HOME/code/seabbs/dotfiles/scripts/load-status.sh")" "$s"

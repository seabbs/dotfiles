#!/bin/bash
# tmux status segment: how much of the cluster's CPU is taken, then your jobs
# as running, waiting and failed today.
# Prints the last answer at once and renews it in the background every 10
# minutes. hpc-brief.py holds the same limit, so the cluster is asked no more
# often than that whatever calls this. Silent without the taskfiles repo.
OUT="$HOME/.cache/taskfiles/hpc/line"
# The share is dimmed, as the other machines' load is.
[ -s "$OUT" ] && printf '#[fg=#7dcfff]%s#[default]  ' "$(sed -E \
  's/ ([0-9]+%)/ #[fg=#6e738d]\1#[fg=#7dcfff]/' "$OUT")"

mtime=$(stat -f %m "$OUT" 2>/dev/null || stat -c %Y "$OUT" 2>/dev/null \
  || echo 0)
[ $(( $(date +%s) - mtime )) -lt 600 ] && exit 0
command -v task >/dev/null 2>&1 || PATH="/opt/homebrew/bin:$PATH"
mkdir -p "$(dirname "$OUT")"
touch "$OUT"  # before asking, so the next tick does not ask as well
(
  tmp="$OUT.$$"
  if task -g hpc:brief LINE=1 >"$tmp" 2>/dev/null; then
    mv "$tmp" "$OUT"
  else
    rm -f "$tmp"
  fi
) </dev/null >/dev/null 2>&1 &
exit 0

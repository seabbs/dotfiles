#!/bin/bash
# How busy this machine is, for the tmux status bar: the 5-minute load as a
# share of its cores. Dim until it matters, amber from 80%, red from 120%,
# where work is queueing for a core.
if [ -r /proc/loadavg ]; then
  read -r _ load _ < /proc/loadavg
  cores=$(nproc)
else
  read -r _ _ load _ <<< "$(sysctl -n vm.loadavg)"
  cores=$(sysctl -n hw.ncpu)
fi
awk -v l="$load" -v c="$cores" 'BEGIN {
  if (c + 0 == 0) exit
  p = 100 * l / c
  col = p >= 120 ? "#ed8796" : p >= 80 ? "#eed49f" : "#6e738d"
  printf "#[fg=%s]%.0f%%#[default]", col, p }'

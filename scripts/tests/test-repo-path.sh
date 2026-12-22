#!/usr/bin/env bash
# Checks where repo-path.sh finds a repo and where it clones one. gh is a stub.
# Usage: test-repo-path.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$(dirname "$HERE")/repo-path.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/repo-path.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
C="$WORK/code"
mkdir -p "$WORK/bin" "$C/EpiAware" "$C/external"
printf '#!/bin/sh\n[ -n "$BROKEN" ] && exit 1\nmkdir -p "$4/.git"\n' > "$WORK/bin/gh"
chmod +x "$WORK/bin/gh"
clone() { git init -q "$1" && git -C "$1" remote add origin "$2"; }
fails=0
is() {  # $1=what $2=expected $3=repo
  local got
  got="$(TMUX='' CODE_DIR="$C" PATH="$WORK/bin:$PATH" bash "$SCRIPT" "$3" \
    2>/dev/null)"
  if [ "$got" = "$2" ]; then echo "ok   $1"
  else echo "FAIL $1: got '$got'"; fails=$((fails + 1)); fi
}
clone "$C/EpiAware/Here.jl" https://github.com/EpiAware/Here.jl.git
clone "$C/external/Wren.jl" https://github.com/JuliaBayes/Wren.jl.git
clone "$C/external/ssh" git@github.com:someone/ssh.git
is "finds one in its owner's folder" "$C/EpiAware/Here.jl" EpiAware/Here.jl
is "owner in another case" "$C/EpiAware/Here.jl" epiaware/Here.jl
is "finds one in external" "$C/external/Wren.jl" JuliaBayes/Wren.jl
is "finds an ssh clone" "$C/external/ssh" someone/ssh
is "same name, other owner: kept apart" "$C/external/other-Wren.jl" other/Wren.jl
is "clones ours into our folder" "$C/EpiAware/New.jl" EpiAware/New.jl
is "clones others' into external" "$C/external/thing" someone/thing
is "refuses a path" "" ../../etc
export BROKEN=1
is "a failed clone gives no path" "" someone/gone
[ "$fails" -eq 0 ] && echo "all pass"
exit "$fails"

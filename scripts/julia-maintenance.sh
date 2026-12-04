#!/bin/bash
# Update Julia via juliaup and precompile active projects.
# "Active" means the repo was modified within the last 30 days.
# Safe to run from cron or interactively.

# cron runs with a minimal PATH that doesn't include juliaup's install dir.
export PATH="$HOME/.juliaup/bin:$PATH"

CODE_DIR="$HOME/code"
STALE_DAYS=30
LOG_DIR="$HOME/.local/share/julia-maintenance"
LOG_FILE="$LOG_DIR/last-run.log"
LOCK_FILE="$LOG_DIR/lock"
mkdir -p "$LOG_DIR"

INTERACTIVE=false
[ -t 1 ] && INTERACTIVE=true

log() {
  printf "%-50s %s\n" "$1" "$2" >> "$LOG_FILE"
  $INTERACTIVE && printf "%-50s %s\n" "$1" "$2"
  return 0
}

# One run at a time. Precompiling several projects can take a while;
# overlapping runs would double up on CPU/memory for no benefit.
# flock isn't part of macOS by default (`brew install flock`, done by
# cli/setup.sh) -- fail loudly rather than let a missing binary make
# `flock -n 9` exit 127, which reads identically to "lock held" below.
command -v flock >/dev/null 2>&1 || {
  echo "flock not found -- run 'brew install flock' (see cli/setup.sh)"
  exit 1
}
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  echo "another run holds the lock, exiting"
  exit 0
fi

: > "$LOG_FILE"
log "julia-maintenance" "$(date '+%Y-%m-%d %H:%M:%S')"

# Update juliaup channels
if command -v juliaup &>/dev/null; then
  juliaup update >> "$LOG_FILE" 2>&1
  log "juliaup" "updated"
else
  log "juliaup" "not found, skipping update"
fi

JULIA="julia"
if ! command -v "$JULIA" &>/dev/null; then
  log "julia" "not found, aborting"
  exit 1
fi

log "julia" "$($JULIA --version 2>&1)"

# A juliaup minor bump moves the default environment (@v1.13 -> @v1.14)
# and leaves every package behind in the old one. The only sign used to be
# startup.jl printing "N REPL package(s) not loaded" at the next REPL, and
# the fix was to run setup-packages.jl by hand. The default channel is
# `release`, which moves on its own, so that bump lands on a morning
# nobody chose. Repopulate here instead, the moment the move is noticed.
MINOR_FILE="$LOG_DIR/julia-minor"
SETUP_PACKAGES="$(cd "$(dirname "$0")/../julia" && pwd)/setup-packages.jl"
MINOR="$($JULIA -e 'print(VERSION.major, ".", VERSION.minor)' 2>/dev/null)"
LAST_MINOR="$(cat "$MINOR_FILE" 2>/dev/null)"

if [ -z "$MINOR" ]; then
  log "default env" "could not read the Julia version, skipping the check"
elif [ "$MINOR" = "$LAST_MINOR" ]; then
  log "default env" "@v$MINOR, unchanged"
else
  log "default env" "@v${LAST_MINOR:-?} -> @v$MINOR, repopulating"
  if [ ! -f "$SETUP_PACKAGES" ]; then
    log "default env" "setup-packages.jl not found at $SETUP_PACKAGES"
  elif $JULIA "$SETUP_PACKAGES" >> "$LOG_FILE" 2>&1; then
    # Stamped only on success, so a failed run tries again tomorrow
    # rather than recording a move it did not finish.
    printf '%s\n' "$MINOR" > "$MINOR_FILE"
    log "default env" "repopulated"
  else
    log "default env" "setup-packages.jl failed, will retry next run"
  fi
fi

# Precompile default environment (startup.jl packages)
log "@v#.# (default env)" "precompiling..."
$JULIA -e 'using Pkg; Pkg.precompile()' >> "$LOG_FILE" 2>&1
log "@v#.# (default env)" "done"

# Find active Julia projects and precompile them
precompiled=0
skipped=0

while IFS= read -r toml; do
  dir=$(dirname "$toml")
  name=${dir#"$CODE_DIR"/}

  # Skip archived repos
  case "$name" in archive/*) skipped=$((skipped + 1)); continue;; esac

  # Skip stale repos (no file modified in last N days)
  recent=$(find "$dir" -maxdepth 2 -name "*.jl" \
    -newer "$dir/Project.toml" -o \
    -name "Project.toml" -mtime "-${STALE_DAYS}" \
    2>/dev/null | head -1)
  if [ -z "$recent" ]; then
    # Check if the Project.toml itself was modified recently
    if ! find "$dir/Project.toml" -mtime "-${STALE_DAYS}" \
        -print -quit 2>/dev/null | grep -q .; then
      log "$name" "skipped (stale)"
      skipped=$((skipped + 1))
      continue
    fi
  fi

  log "$name" "precompiling..."
  $JULIA --project="$dir" \
    -e 'using Pkg; try Pkg.resolve() catch end; Pkg.instantiate(); Pkg.precompile()' \
    >> "$LOG_FILE" 2>&1
  log "$name" "done"
  precompiled=$((precompiled + 1))
done < <(find "$CODE_DIR" -maxdepth 4 -name "Project.toml" \
  -not -path "*/archive/*" \
  -not -path "*/.julia/*" \
  -not -path "*/.git/*" \
  2>/dev/null | sort)

log "---" ""
log "done" "$precompiled precompiled, $skipped skipped"
log "finished" "$(date '+%Y-%m-%d %H:%M:%S')"

#!/bin/bash
# bot-state.sh — keep a bot's ledger in a git repository, so a bot that
# runs on a host with no disk of its own still remembers what it did.
#
# The bots keep their state in $HOME/.local/share/<bot>: when the bot was
# switched on, when it last polled, and the append-only ledger of what it
# posted and what that cost. On archie that survives because the box does.
# A cloud routine gets a fresh container every run, so the same files
# vanish between runs, and a bot that cannot remember a review is a bot
# that posts it again.
#
# So the state lives in a private repository and is pulled in before the
# run and pushed back after it. GitHub stays the first source of truth for
# "have we reviewed this" — see last_bot_review in review-bot.sh — and this
# is the local record that outlives the container and carries what GitHub
# does not: cost, turns, and how many re-reviews an agent has asked for.
#
# Usage:
#   BOT_NAME=review-bot bot-state.sh pull    restore state before a run
#   BOT_NAME=review-bot bot-state.sh push    save it after one
#   BOT_NAME=review-bot bot-state.sh status  say what it would do
#
# Configuration:
#   BOT_STATE_REPO   owner/repo holding the state (default seabbs/bot-state)
#   BOT_STATE_BRANCH branch within it (default main)
#   BOT_STATE_OFF    set to 1 to make pull and push no-ops
#
# On a host that keeps its own disk this is not needed, and BOT_STATE_OFF
# turns it off without removing the calls.
#
# Both commands are best effort by design. A bot whose state repo is
# unreachable should still review; it just loses the memory of this run,
# and GitHub still stops it posting twice. Only a push that would lose
# already-committed work is treated as an error.
set -uo pipefail

BOT_NAME="${BOT_NAME:?bot-state.sh needs BOT_NAME}"
. "$(dirname "$0")/bot-common.sh"

STATE_REPO="${BOT_STATE_REPO:-seabbs/bot-state}"
STATE_BRANCH="${BOT_STATE_BRANCH:-main}"
REPO_DIR="$CACHE_DIR/state-repo"
# Where this bot's files sit inside the state repo.
SUBDIR="$BOT_NAME"

# What is worth carrying between runs. Everything else under $STATE_DIR is
# per-run scratch (last-run.log, the raw model output) and is deliberately
# left behind rather than committed to a repo on every poll.
TRACKED="since last-poll reviews.log"
TRACKED_DIRS="posted"

usage() { sed -n '2,34p' "$0"; }

if [ "${BOT_STATE_OFF:-0}" = "1" ]; then
  log "bot-state: BOT_STATE_OFF set, nothing to do"
  exit 0
fi

# git inside the state repo. Identity is set per invocation rather than
# globally, so this never writes to the user's git config.
sgit() {
  git -C "$REPO_DIR" \
    -c user.name="seabbs-bot" \
    -c user.email="signin@samabbott.co.uk" \
    -c commit.gpgsign=false "$@"
}

clone_or_fetch() {
  # A mirror left over from a different BOT_STATE_REPO would be fetched
  # from and pushed to without a word, so the run would read and write
  # the wrong ledger. Drop it and clone again instead.
  if [ -d "$REPO_DIR/.git" ] \
    && [ "$(git -C "$REPO_DIR" remote get-url origin 2>/dev/null)" \
         != "$STATE_REPO" ] \
    && [ "$(git -C "$REPO_DIR" remote get-url origin 2>/dev/null)" \
         != "https://github.com/$STATE_REPO.git" ]; then
    log "bot-state: mirror points elsewhere, cloning $STATE_REPO again"
    rm -rf "$REPO_DIR"
  fi
  if [ -d "$REPO_DIR/.git" ]; then
    sgit fetch --quiet origin "$STATE_BRANCH" || return 1
    sgit checkout --quiet -B "$STATE_BRANCH" "origin/$STATE_BRANCH" || return 1
    return 0
  fi
  rm -rf "$REPO_DIR"
  mkdir -p "$(dirname "$REPO_DIR")"
  gh repo clone "$STATE_REPO" "$REPO_DIR" -- \
    --branch "$STATE_BRANCH" --quiet >/dev/null 2>&1
}

cmd_pull() {
  if ! clone_or_fetch; then
    log "bot-state: could not read $STATE_REPO, starting from local state"
    return 0
  fi
  local src="$REPO_DIR/$SUBDIR"
  [ -d "$src" ] || { log "bot-state: no state for $BOT_NAME yet"; return 0; }
  # Merged into what is here, not copied over it. A fresh container has
  # nothing to lose either way, but a host with its own disk does: a run
  # whose push failed still holds rows that the repo has never seen, and
  # a plain copy would drop them at the next pull.
  merge_into "$STATE_DIR" "$src"
  log "bot-state: restored $BOT_NAME state from $STATE_REPO"
}

cmd_push() {
  if [ ! -d "$REPO_DIR/.git" ] && ! clone_or_fetch; then
    log "bot-state: could not reach $STATE_REPO, this run is not recorded"
    return 1
  fi
  local dest="$REPO_DIR/$SUBDIR"
  stage_files "$dest" || return 1
  commit_staged
  case $? in 1) return 0 ;; 2) return 1 ;; esac

  # Another host may have pushed while this run was reviewing. Resolve by
  # rebuilding the commit on top of whatever is now on the branch rather
  # than by rebasing: git would hand back a file full of conflict markers
  # and both of the rules below operate on content, not on hunks.
  local try keep
  for try in 1 2 3; do
    if sgit push --quiet origin "$STATE_BRANCH" >/dev/null 2>&1; then
      log "bot-state: pushed $BOT_NAME state"
      return 0
    fi
    sgit fetch --quiet origin "$STATE_BRANCH" >/dev/null 2>&1 || break
    keep="$CACHE_DIR/state-merge"
    rm -rf "$keep"
    mkdir -p "$keep"
    cp -R "$dest/." "$keep/" 2>/dev/null
    sgit reset --hard --quiet "origin/$STATE_BRANCH" >/dev/null 2>&1
    # merge_into has already written the files into $dest, so staging
    # them again from $keep would put the unmerged copy straight back.
    merge_into "$dest" "$keep"
    commit_staged
    case $? in 1) return 0 ;; 2) return 1 ;; esac
  done
  log "bot-state: could not push $BOT_NAME state after 3 tries"
  return 1
}

# Copy this run's state into the repo.
stage_files() {
  local dest="$1" src="${2:-$STATE_DIR}" f
  mkdir -p "$dest" || return 1
  for f in $TRACKED; do
    [ -f "$src/$f" ] && cp "$src/$f" "$dest/$f"
  done
  for f in $TRACKED_DIRS; do
    [ -d "$src/$f" ] || continue
    mkdir -p "$dest/$f"
    cp -R "$src/$f/." "$dest/$f/" 2>/dev/null
  done
  return 0
}

# 0 committed, 1 nothing to commit, 2 the commit itself failed. Three
# outcomes rather than two: the callers stop on 1 and report success, so
# folding a failed commit into it would have a run that saved nothing
# announce that it had.
commit_staged() {
  sgit add -A "$SUBDIR" >/dev/null 2>&1
  if sgit diff --cached --quiet; then
    log "bot-state: nothing changed this run"
    return 1
  fi
  if ! sgit commit --quiet -m "$BOT_NAME: state at $(now_iso)" \
    >/dev/null 2>&1; then
    log "bot-state: could not commit $BOT_NAME state"
    return 2
  fi
  return 0
}

# Fold our files (in $2) into whatever the branch now holds (in $1). The
# two kinds of file want different answers, so neither git's rule nor a
# blanket one would do: the ledger is append only and both sets of rows
# are real, while since and last-poll hold one timestamp each and the
# later one is the true one.
merge_into() {
  local theirs="$1" ours="$2" f
  # The branch may now be at a commit with no directory for this bot at
  # all, which is what a second bot pushing to the same state repo
  # between our fetch and our push looks like. Without this the copies
  # below fail and the run loses its ledger without saying so.
  mkdir -p "$theirs"
  for f in $TRACKED; do
    [ -f "$ours/$f" ] || continue
    if [ ! -f "$theirs/$f" ]; then
      cp "$ours/$f" "$theirs/$f"
      continue
    fi
    case "$f" in
      *.log)
        # Both sets of rows, in time order, each row once. The first
        # field is the timestamp, so a plain sort is a time sort.
        sort -u "$theirs/$f" "$ours/$f" > "$theirs/$f.merged" ;;
      since)
        # The earlier one. since is the line under which PRs are too old
        # to pick up automatically, so taking the later of two would
        # silently raise the floor and skip everything opened between
        # them.
        sort "$theirs/$f" "$ours/$f" | head -1 > "$theirs/$f.merged" ;;
      *)
        # The later one. One line, not a list: two timestamps where the
        # reader expects one would have review-bot read the pair as a
        # date and skip every PR.
        sort "$theirs/$f" "$ours/$f" | tail -1 > "$theirs/$f.merged" ;;
    esac
    # Only replace the file if the merge produced something. A sort that
    # fails leaves an empty .merged, and moving that over the ledger
    # would lose every row rather than the run that could not be added.
    if [ -s "$theirs/$f.merged" ]; then
      mv "$theirs/$f.merged" "$theirs/$f"
    else
      log "bot-state: merge of $f produced nothing, keeping what was there"
      rm -f "$theirs/$f.merged"
    fi
  done
  for f in $TRACKED_DIRS; do
    [ -d "$ours/$f" ] || continue
    mkdir -p "$theirs/$f"
    cp -R "$ours/$f/." "$theirs/$f/" 2>/dev/null
  done
}

cmd_status() {
  echo "bot:    $BOT_NAME"
  echo "repo:   $STATE_REPO ($STATE_BRANCH)"
  echo "local:  $STATE_DIR"
  echo "mirror: $REPO_DIR"
  local f
  for f in $TRACKED; do
    if [ -f "$STATE_DIR/$f" ]; then
      echo "  $f: $(wc -l < "$STATE_DIR/$f" | tr -d ' ') line(s)"
    else
      echo "  $f: absent"
    fi
  done
}

case "${1:-}" in
  pull) cmd_pull ;;
  push) cmd_push ;;
  status) cmd_status ;;
  -h|--help|"") usage ;;
  *) echo "bot-state.sh: unknown command: $1" >&2; usage >&2; exit 1 ;;
esac

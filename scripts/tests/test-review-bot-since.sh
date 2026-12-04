#!/bin/bash
# Checks that REVIEW_BOT_SINCE pins the window a run searches in.
#
# A cloud run gets a fresh container, so its state directory is empty
# every time. Without this, every run is a first run: the stamp is set to
# now and `created:>=now` matches no pull request, so the automatic path
# never finds anything. Verifies:
#
#   1. with REVIEW_BOT_SINCE set, the search carries that stamp.
#   2. it wins over a stamp already on disk, so a stale container image
#      cannot pin the window somewhere old.
#   3. without it the old behaviour stands: a first run stamps now.
#
# Usage: test-review-bot-since.sh [path-to-scripts-dir]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC_SCRIPTS="${1:-$(dirname "$HERE")}"
STUB_GH="$HERE/stub-gh-review-bot"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rbs-test.XXXXXX")"
[ -n "${RB_TEST_KEEP:-}" ] || trap 'rm -rf "$WORK"' EXIT

D="$WORK/dotfiles"
mkdir -p "$D/scripts"
cp "$SRC_SCRIPTS/review-bot.sh" "$SRC_SCRIPTS/bot-common.sh" \
   "$SRC_SCRIPTS/review-bot-format.jq" "$SRC_SCRIPTS/review-bot-rounds.sh" \
   "$D/scripts/"
chmod +x "$D/scripts/review-bot.sh"
printf '#!/bin/bash\necho "test-token-$1"\n' \
  > "$D/scripts/review-bot-token.sh"
chmod +x "$D/scripts/review-bot-token.sh"

fail=0
pass() { echo "PASS: $1"; }
bad()  { echo "FAIL: $1"; fail=1; }

# Lists without naming a PR, so the search query is built and logged.
run() {
  local h="$WORK/home-$1"; shift
  mkdir -p "$h/.local/bin"
  cp "$STUB_GH" "$h/.local/bin/gh"
  chmod +x "$h/.local/bin/gh"
  printf '#!/bin/sh\nexit 1\n' > "$h/.local/bin/claude"
  chmod +x "$h/.local/bin/claude"
  CALLS="$h/calls.log"
  STAMP="$h/.local/share/review-bot/since"
  env HOME="$h" RB_TEST_CALLS="$CALLS" RB_TEST_COMMENTS="$h/comments.log" \
    REVIEW_BOT_KEY=dummy REVIEW_BOT_SANDBOX=0 "$@" \
    "$D/scripts/review-bot.sh" --list \
    > "$h/run.out" 2>&1
}

PINNED=2026-01-02T03:04:05Z

run pinned env REVIEW_BOT_SINCE="$PINNED"
if grep -q "created:>=$PINNED" "$CALLS" 2>/dev/null; then
  pass "the search window comes from REVIEW_BOT_SINCE"
else
  bad "the search did not use the pinned stamp: $(cat "$CALLS" 2>/dev/null)"
fi

# A stamp already on disk, which the environment must override.
h2="$WORK/home-stale"
mkdir -p "$h2/.local/share/review-bot"
echo "2020-01-01T00:00:00Z" > "$h2/.local/share/review-bot/since"
run stale env REVIEW_BOT_SINCE="$PINNED"
if grep -q "created:>=$PINNED" "$CALLS" 2>/dev/null \
  && ! grep -q "created:>=2020-" "$CALLS" 2>/dev/null; then
  pass "REVIEW_BOT_SINCE wins over a stamp left on disk"
else
  bad "a disk stamp beat the environment: $(cat "$CALLS" 2>/dev/null)"
fi

run unset env RB_TEST_UNUSED=1
today="$(date -u +%Y-%m-%d)"
if grep -q "created:>=$today" "$CALLS" 2>/dev/null \
  && grep -q "^$today" "$STAMP" 2>/dev/null; then
  pass "a first run with no stamp still starts from now"
else
  bad "the first run did not stamp now: $(cat "$STAMP" 2>/dev/null)"
fi

[ "$fail" -eq 0 ] && echo "all review-bot since tests passed"
exit "$fail"

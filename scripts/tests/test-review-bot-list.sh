#!/bin/bash
# Checks that --list --json is a usable handover to another agent.
#
# The cloud routine runs review-bot.sh itself, but a driver that wants to
# know what is queued before committing an hour to it reads --list --json.
# That output has to come from the same gates as the real run, not from a
# second copy of them, and it has to be parseable. Verifies:
#
#   1. --list --json prints one JSON array and nothing else on stdout.
#   2. the entry carries what a caller needs: repo, number, reason, sha,
#      title, url and the line count.
#   3. --list on its own prints nothing on stdout. Its account of what it
#      would do goes to the log, so a caller that parses stdout does not
#      have to strip prose out of it first.
#   4. neither form posts anything.
#
# Usage: test-review-bot-list.sh [path-to-scripts-dir]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC_SCRIPTS="${1:-$(dirname "$HERE")}"
STUB_GH="$HERE/stub-gh-review-bot"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rbl-test.XXXXXX")"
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

run() {
  local h="$WORK/home-$1"; shift
  mkdir -p "$h/.local/bin"
  cp "$STUB_GH" "$h/.local/bin/gh"
  chmod +x "$h/.local/bin/gh"
  # review-bot.sh replaces PATH with a fixed list led by $HOME/.local/bin,
  # and refuses to start without claude on it. Listing never calls the
  # model, so a file that exists is enough.
  printf '#!/bin/sh\nexit 1\n' > "$h/.local/bin/claude"
  chmod +x "$h/.local/bin/claude"
  HOME="$h" RB_TEST_CALLS="$h/calls.log" RB_TEST_COMMENTS="$h/comments.log" \
    RB_TEST_SHA=cafef00d RB_TEST_FILES_LINES=10 \
    REVIEW_BOT_KEY=dummy REVIEW_BOT_SANDBOX=0 \
    "$D/scripts/review-bot.sh" --pr epinowcast/epinowcast#834 "$@" \
    2>"$h/err.log"
}

out="$(run json --list --json)"

if jq -e 'type == "array"' <<< "$out" >/dev/null 2>&1; then
  pass "--list --json prints a JSON array"
else
  bad "--list --json did not print a JSON array: $out"
fi

entry="$(jq -r '.[0] // empty' <<< "$out" 2>/dev/null)"
missing=""
for f in repo number reason title url sha lines; do
  jq -e --arg f "$f" 'has($f) and (.[$f] != null)' <<< "$entry" \
    >/dev/null 2>&1 || missing="$missing $f"
done
if [ -z "$missing" ]; then
  pass "the entry carries everything a caller needs"
else
  bad "the entry is missing:$missing"
fi

if [ "$(jq -r '.repo' <<< "$entry" 2>/dev/null)" = "epinowcast/epinowcast" ] \
  && [ "$(jq -r '.number' <<< "$entry" 2>/dev/null)" = "834" ] \
  && [ "$(jq -r '.sha' <<< "$entry" 2>/dev/null)" = "cafef00d" ]; then
  pass "repo, number and head sha are the PR's own"
else
  bad "the entry describes the wrong PR: $entry"
fi

plain="$(run plain --list)"
if [ -z "$plain" ]; then
  pass "--list on its own leaves stdout empty"
else
  bad "--list printed to stdout: $plain"
fi

posted=0
for h in "$WORK"/home-*; do
  [ -f "$h/comments.log" ] && posted=1
  grep -q 'pulls/834/reviews' "$h/calls.log" 2>/dev/null && posted=1
done
if [ "$posted" = "0" ]; then
  pass "listing posts nothing"
else
  bad "listing posted something"
fi

[ "$fail" -eq 0 ] && echo "all review-bot list tests passed"
exit "$fail"

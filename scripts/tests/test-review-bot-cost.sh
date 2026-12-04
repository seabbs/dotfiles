#!/bin/bash
# Checks that the cost of a review reaches the ledger.
#
# run_review is called in a command substitution, so a variable set there
# dies with the subshell. That left every row of the ledger with an empty
# cost and every log line reading "cost $? over ? turns", which defeats
# the point of recording it. Verifies:
#
#   1. the cost and turn count the model reported land in the ledger row
#      and in the log line.
#   2. a model answer carrying no cost leaves the column empty rather than
#      repeating the previous review's figure.
#   3. with REVIEW_BOT_REQUIRE_SANDBOX set and no sandbox available, the
#      pull request is not read at all. That is the setting for a host
#      holding the app key, where an unsandboxed read is worse than no
#      review.
#
# Usage: test-review-bot-cost.sh [path-to-scripts-dir]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC_SCRIPTS="${1:-$(dirname "$HERE")}"
STUB_GH="$HERE/stub-gh-review-bot"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rbc-test.XXXXXX")"
[ -n "${RB_TEST_KEEP:-}" ] || trap 'rm -rf "$WORK"' EXIT

D="$WORK/dotfiles"
mkdir -p "$D/scripts"
cp "$SRC_SCRIPTS/review-bot.sh" "$SRC_SCRIPTS/bot-common.sh" \
   "$SRC_SCRIPTS/review-bot-format.jq" "$SRC_SCRIPTS/review-bot-rounds.sh" \
   "$D/scripts/"
chmod +x "$D/scripts/review-bot.sh"
printf '#!/bin/bash\necho "test-token-$1"\n' > "$D/scripts/review-bot-token.sh"
chmod +x "$D/scripts/review-bot-token.sh"

# A repository the bot can actually check out, with the PR ref it fetches.
ORIGIN="$WORK/origin"
git init -q -b main "$ORIGIN"
mkdir -p "$ORIGIN/R"
printf 'x <- 1\n' > "$ORIGIN/R/big.R"
git -C "$ORIGIN" -c user.name=t -c user.email=t@t add -A
git -C "$ORIGIN" -c user.name=t -c user.email=t@t commit -qm change
SHA="$(git -C "$ORIGIN" rev-parse HEAD)"
git -C "$ORIGIN" update-ref "refs/pull/834/head" "$SHA"

fail=0
pass() { echo "PASS: $1"; }
bad()  { echo "FAIL: $1"; fail=1; }

# $1 names the run, $2 is the JSON the fake claude returns.
run() {
  local h="$WORK/home-$1"; shift
  local answer="$1"
  mkdir -p "$h/.local/bin"
  cp "$STUB_GH" "$h/.local/bin/gh"
  chmod +x "$h/.local/bin/gh"
  printf '#!/bin/bash\ncat <<%s\n%s\n%s\n' EOF "$answer" EOF \
    > "$h/.local/bin/claude"
  chmod +x "$h/.local/bin/claude"
  HOME="$h" RB_TEST_CALLS="$h/calls.log" RB_TEST_COMMENTS="$h/comments.log" \
    RB_TEST_SHA="$SHA" RB_TEST_FILES_LINES=10 RB_TEST_ORIGIN="$ORIGIN" \
    REVIEW_BOT_KEY=dummy REVIEW_BOT_SANDBOX=0 \
    REVIEW_BOT_REQUIRE_SANDBOX="${REQ_SANDBOX:-}" \
    "$D/scripts/review-bot.sh" --pr epinowcast/epinowcast#834 \
    > "$h/run.out" 2>&1
  LEDGER="$h/.local/share/review-bot/reviews.log"
  BOTLOG="$h/.local/share/review-bot/last-run.log"
}

REVIEW='{\"summary\":\"fine\",\"detail\":\"\",\"comments\":[]}'
run priced "{\"result\":\"$REVIEW\",\"total_cost_usd\":0.42,\"num_turns\":3}"

if [ -f "$LEDGER" ] \
  && [ "$(awk -F'\t' 'END {print $6}' "$LEDGER")" = "0.42" ]; then
  pass "the cost reaches the ledger row"
else
  bad "the ledger row has no cost: $(cat "$LEDGER" 2>/dev/null)"
fi

if grep -q 'cost \$0.42 over 3 turns' "$BOTLOG" 2>/dev/null; then
  pass "the log line names the cost and the turn count"
else
  bad "the log line is still unfilled: $(grep cost "$BOTLOG" 2>/dev/null)"
fi

run unpriced "{\"result\":\"$REVIEW\"}"
if [ -f "$LEDGER" ] \
  && [ -z "$(awk -F'\t' 'END {print $6}' "$LEDGER")" ]; then
  pass "a model answer with no cost leaves the column empty"
else
  bad "an unpriced review reported a cost: $(cat "$LEDGER" 2>/dev/null)"
fi

REQ_SANDBOX=1 run strict \
  "{\"result\":\"$REVIEW\",\"total_cost_usd\":0.99,\"num_turns\":1}"
if ! grep -q '0.99' "$LEDGER" 2>/dev/null \
  && [ ! -s "$WORK/home-strict/comments.log" ]; then
  pass "no sandbox and REVIEW_BOT_REQUIRE_SANDBOX set reviews nothing"
else
  bad "an unsandboxed review was posted: $(tail -n 1 "$LEDGER" 2>/dev/null)"
fi

[ "$fail" -eq 0 ] && echo "all review-bot cost tests passed"
exit "$fail"

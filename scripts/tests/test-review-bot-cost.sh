#!/bin/bash
# Checks that the cost of a review reaches the ledger.
#
# run_review is called in a command substitution, so it runs in a
# subshell. It used to set LAST_COST and LAST_TURNS there, which meant
# every row of the ledger recorded an empty cost and every log line read
# "cost $? over ? turns". The point of the ledger is that a run which
# suddenly costs ten times the usual shows up here rather than on a bill,
# so an empty column defeats it. Verifies:
#
#   1. the cost and turn count the model reported land in the ledger row
#      and in the log line.
#   2. a model answer carrying no cost leaves the column empty rather than
#      repeating the previous review's figure.
#   3. with BOT_STATE_REPO set, the row reaches the state repo without
#      anything having to remember to call bot-state.sh. The cloud
#      routine's memory depends on that happening by itself.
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
   "$SRC_SCRIPTS/bot-state.sh" "$D/scripts/"
chmod +x "$D/scripts/review-bot.sh" "$D/scripts/bot-state.sh"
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
    BOT_STATE_REPO="${BOT_STATE_REPO:-}" \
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

# The state repo, reached without the caller asking for it.
STATE_ORIGIN="$WORK/state.git"
git init -q --bare -b main "$STATE_ORIGIN"
sseed="$WORK/state-seed"
git init -q -b main "$sseed"
echo seed > "$sseed/README.md"
git -C "$sseed" -c user.name=t -c user.email=t@t add -A
git -C "$sseed" -c user.name=t -c user.email=t@t commit -qm init
git -C "$sseed" push -q "$STATE_ORIGIN" main

BOT_STATE_REPO="$STATE_ORIGIN" run shared \
  "{\"result\":\"$REVIEW\",\"total_cost_usd\":0.55,\"num_turns\":2}"
pushed="$WORK/pushed"
git clone -q "$STATE_ORIGIN" "$pushed"
if grep -q '0.55' "$pushed/review-bot/reviews.log" 2>/dev/null; then
  pass "the row reaches the state repo with no extra call"
else
  bad "the state repo has no ledger: $(ls -R "$pushed" 2>/dev/null)"
fi

[ "$fail" -eq 0 ] && echo "all review-bot cost tests passed"
exit "$fail"

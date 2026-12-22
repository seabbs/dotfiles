#!/bin/bash
# Checks that triage.sh puts the right things at the top and keeps the
# noise out of the way.
#
# No bats/shellspec harness exists for these scripts, so this stubs `gh`
# and a `gh-notify.sh` beside a copy of triage.sh, which resolves both
# from its own directory. Verifies:
#
#   1. asks come first. They are the only rows nobody else will chase.
#   2. a dependency bump is moved under its own heading rather than
#      sitting in the queue. They outnumber real review requests here by
#      about four to one, so leaving them in hides everything else.
#   3. a review request from a person stays in the queue, with their name.
#   4. an item already listed is not listed again further down.
#   5. a ci_activity notification becomes a CI row.
#   6. each row carries the repo, number and thread an action needs.
#   7. an ask on an issue is typed issue, not pr. Opening an issue number
#      in octo's review mode fails.
#   8. a CI row for a check suite carries no number. Its subject URL ends
#      in a check suite id, which is numeric and is not a pull request.
#   9. --dismiss marks the thread read.
#  10. the comment --ask posts starts a line with the bot's name, which is
#      the whole of its contract with the bot's scan.
#  11. an empty ask posts nothing.
#  12. a comment from a person is listed, one from a bot or in a repo you
#      only watch is not.
#
# Usage: test-triage.sh [path-to-scripts-dir]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC_SCRIPTS="${1:-$(dirname "$HERE")}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tr-test.XXXXXX")"
[ -n "${TR_TEST_KEEP:-}" ] || trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin" "$WORK/scripts"
cp "$HERE/stub-gh-triage" "$WORK/bin/gh"
cp "$SRC_SCRIPTS/triage.sh" "$WORK/scripts/triage.sh"
chmod +x "$WORK/bin/gh" "$WORK/scripts/triage.sh"

# The notify half is stubbed rather than run: its own behaviour has its
# own test, and what matters here is what triage does with the answer.
cat > "$WORK/scripts/gh-notify.sh" <<'NOTIFY'
#!/bin/bash
printf 'ask\tseabbs-bot\tmention\t%s\t1276\t%s\t111\tpr\n' \
  "seabbs/bdbv-hub-modelling" "Fine-tuning question"
printf 'ask\tseabbs-bot\tmention\t%s\t88\t%s\t444\tissue\n' \
  "seabbs/dotfiles" "An ask on an issue"
printf 'keep\t%s\tci_activity\t%s\t77\t%s\t222\tpr\n' \
  "github-actions[bot]" "EpiAware/Foo.jl" "AD workflow failed"
printf 'keep\t%s\tci_activity\t%s\t\t%s\t555\t\n' \
  "github-actions[bot]" "EpiAware/Bar.jl" "A check suite, no PR"
printf 'keep\tkaitejohnson\tcomment\tseabbs/x\t5\tA reply to you\t666\tpr\n'
printf 'keep\tcodecov[bot]\tcomment\tseabbs/x\t6\tA bot reply\t777\tpr\n'
printf 'keep\tdumetro\tsubscribed\tWHO/y\t7\tOnly watching\t888\tpr\n'
printf 'muted\tseabbs-bot\tmention\tseabbs/other\t9\tpure noise\t333\tpr\n'
NOTIFY
chmod +x "$WORK/scripts/gh-notify.sh"
cat > "$WORK/scripts/gh-people.sh" <<'PEOPLE'
#!/bin/bash
echo "people $*" >> "$TR_TEST_CALLS"
[ "$1" = "--dismiss" ] && exit 0
now=$(date +%s)
printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
  @YOU sbfnk seabbs/z 31 "Named you" issue $((now - 7200)) "said:z31" \
  SAID kaitejohnson seabbs/x 5 "A reply to you" pr $((now - 200000)) "said:x5" \
  NEW ch-holt seabbs/z 32 "Just opened" issue "$now" "said:z32"
PEOPLE
chmod +x "$WORK/scripts/gh-people.sh"

export TR_TEST_CALLS="$WORK/calls.log"
export PATH="$WORK/bin:$PATH"
: > "$TR_TEST_CALLS"

out="$("$WORK/scripts/triage.sh" --list 2>/dev/null)"
disp="$(cut -d$'\t' -f1 <<< "$out")"

fail=0
pass() { echo "PASS: $1"; }
bad()  { echo "FAIL: $1"; fail=1; }

line_of() { grep -n -- "$1" <<< "$disp" | head -1 | cut -d: -f1; }

[ "$(sed -n '1p' <<< "$disp" | cut -c1-3)" = "ASK" ] \
  && pass "asks come first" || bad "the first row is not an ask"

if grep -q "^BUMP .*dependabot" <<< "$disp"; then
  pass "a dependency bump is labelled as one"
else
  bad "the dependabot PR was not marked BUMP"
fi

if [ "$(line_of 'BUMP')" -gt "$(line_of 'REV  kaitejohnson')" ]; then
  pass "bumps sit below the real review requests"
else
  bad "a bump outranked a person's review request"
fi

grep -q "REV  kaitejohnson .*A person asks for review" <<< "$disp" \
  && pass "a person's review request keeps their name" \
  || bad "the human review request is missing or unnamed"

if [ "$(grep -c "1276\|Already an ask\|Fine-tuning question" <<< "$disp")" \
  -eq 1 ]; then
  pass "an item already listed is not listed again"
else
  bad "a duplicate row appeared for an item already listed"
fi

# 13 chars wide, so the actor shows as github-action
grep -q "^CI   github-action" <<< "$disp" \
  && pass "a ci_activity notification becomes a CI row" \
  || bad "the CI notification did not become a row"

grep -q "^SAID kaitejohnson .*A reply to you" <<< "$disp" \
  && pass "a person's comment is listed" \
  || bad "a person's comment is missing"

grep -q "A bot reply\|Only watching" <<< "$disp" \
  && bad "a bot comment or a watched repo was listed as someone talking" \
  || pass "bot comments and watched repos are not"

[ "$(grep -c "A reply to you" <<< "$disp")" -eq 1 ] \
  && pass "a thread in both the inbox and gh-people is listed once" \
  || bad "a reply was listed twice"

grep -q "^@YOU sbfnk .* 2h Named you" <<< "$disp" \
  && pass "someone naming you is listed, with how long ago" \
  || bad "the @YOU row is missing"

grep -q "Just opened" <<< "$disp" \
  && bad "a new issue nobody asked you about is in prefix y" \
  || pass "new issues are only in the people list"

grep -q "pure noise" <<< "$disp" \
  && bad "a muted row leaked into the list" \
  || pass "muted rows stay out"

askrow="$(grep -m1 '^ASK' <<< "$out")"
IFS=$'\t' read -r _ type repo number thread <<< "$askrow"
if [ "$repo" = "seabbs/bdbv-hub-modelling" ] && [ "$number" = "1276" ] \
  && [ "$thread" = "111" ] && [ "$type" = "pr" ]; then
  pass "rows carry the repo, number and thread an action needs"
else
  bad "row fields wrong: type=$type repo=$repo n=$number thread=$thread"
fi

issuerow="$(grep -m1 'An ask on an issue' <<< "$out")"
IFS=$'\t' read -r _ type _ _ _ <<< "$issuerow"
[ "$type" = "issue" ] \
  && pass "an ask on an issue is typed issue" \
  || bad "an issue ask was typed $type"

cirow="$(grep -m1 'A check suite, no PR' <<< "$out")"
# Split on a non-whitespace separator, as triage.sh does: this row has
# empty fields and a run of tabs reads as one.
IFS=$'\037' read -r _ type repo number thread \
  <<< "${cirow//$'\t'/$'\037'}"
if [ -z "$number" ] && [ -z "$type" ] && [ "$thread" = "555" ]; then
  pass "a check suite row carries no number to act on"
else
  bad "a check suite row was actionable: type=$type n=$number"
fi

# The actions, which only run when a row is chosen, so they are driven
# here directly rather than through fzf.
run_triage() { "$WORK/scripts/triage.sh" "$@" 2>&1; }

: > "$TR_TEST_CALLS"
run_triage --dismiss 222 >/dev/null
grep -q 'api -X PATCH notifications/threads/222' "$TR_TEST_CALLS" \
  && pass "--dismiss marks the thread read" \
  || bad "--dismiss did not patch the thread: $(cat "$TR_TEST_CALLS")"

: > "$TR_TEST_CALLS"
out_ask="$(run_triage --ask seabbs/dotfiles 100 "fix the failing test")"
if grep -q 'issue comment 100 -R seabbs/dotfiles' "$TR_TEST_CALLS" \
  && grep -q -- '--body @seabbs-bot fix the failing test' \
       "$TR_TEST_CALLS"; then
  pass "the ask starts a line with the bot's name"
else
  bad "the ask body is wrong: $(cat "$TR_TEST_CALLS")"
fi

: > "$TR_TEST_CALLS"
run_triage --ask seabbs/dotfiles 100 "" >/dev/null
if grep -q 'issue comment' "$TR_TEST_CALLS"; then
  bad "an empty ask posted something: $(cat "$TR_TEST_CALLS")"
else
  pass "an empty ask posts nothing"
fi

: > "$TR_TEST_CALLS"
run_triage --dismiss said:z31 >/dev/null
if grep -q 'people --dismiss said:z31' "$TR_TEST_CALLS" \
  && ! grep -q PATCH "$TR_TEST_CALLS"; then
  pass "dismissing a person's row leaves the inbox alone"
else
  bad "dismiss went to the wrong place: $(cat "$TR_TEST_CALLS")"
fi

: > "$TR_TEST_CALLS"
ppl="$(TMUX='' run_triage --people seabbs/z)"
if grep -q "Just opened" <<< "$ppl" \
  && grep -q 'people --repo seabbs/z' "$TR_TEST_CALLS"; then
  pass "--people asks about one repo and shows new issues"
else
  bad "--people is wrong: $ppl"
fi

echo
if [ "$fail" -eq 0 ]; then
  echo "all triage checks passed"
else
  echo "triage checks FAILED"
fi
exit "$fail"

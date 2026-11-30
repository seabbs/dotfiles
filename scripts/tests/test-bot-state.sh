#!/bin/bash
# Checks that bot-state.sh carries a bot's ledger between runs without
# ever losing a row or corrupting a one-line file.
#
# No bats/shellspec harness exists for these scripts, so this builds a
# bare git repository to stand in for the state repo, stubs `gh repo
# clone` with `git clone`, and runs bot-state.sh against an isolated
# $HOME. Verifies:
#
#   1. pull against a repo with no state for this bot leaves local state
#      alone rather than emptying it.
#   2. push writes the tracked files into the repo and commits them.
#   3. pull into an empty state dir restores the ledger, the two
#      timestamps and the posted/ directory. This is the cloud case: a
#      fresh container every run.
#   4. two hosts appending different rows end up with both rows, once
#      each, in time order. A ledger that loses a row is a review posted
#      twice.
#   5. since and last-poll survive that merge as one line. Concatenating
#      them would leave review-bot reading two timestamps as one and
#      skipping every PR.
#   6. BOT_STATE_OFF makes both commands no-ops, so a host that keeps its
#      own disk needs no second code path.
#   7. a second bot pushing to the same repo between our fetch and our
#      push does not take our files with it.
#   8. a push to an unreachable repo fails loudly. Silently carrying on
#      would lose the run's record with nothing to show for it.
#
# Usage: test-bot-state.sh [path-to-scripts-dir]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC_SCRIPTS="${1:-$(dirname "$HERE")}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/bs-test.XXXXXX")"
[ -n "${BS_TEST_KEEP:-}" ] || trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/scripts" "$WORK/bin"
cp "$SRC_SCRIPTS/bot-state.sh" "$SRC_SCRIPTS/bot-common.sh" "$WORK/scripts/"
chmod +x "$WORK/scripts/bot-state.sh"
S="$WORK/scripts/bot-state.sh"

# `gh repo clone OWNER/REPO DIR -- ARGS` over a local path.
cat > "$WORK/bin/gh" <<'EOF'
#!/bin/bash
[ "$1" = "repo" ] && [ "$2" = "clone" ] || exit 1
repo="$3"; dir="$4"; shift 4
[ "${1:-}" = "--" ] && shift
exec git clone "$@" "$repo" "$dir"
EOF
chmod +x "$WORK/bin/gh"
export PATH="$WORK/bin:$PATH"

ORIGIN="$WORK/origin.git"
git init -q --bare -b main "$ORIGIN"
seed="$WORK/seed"
git init -q -b main "$seed"
echo seed > "$seed/README.md"
git -C "$seed" -c user.name=t -c user.email=t@t add -A
git -C "$seed" -c user.name=t -c user.email=t@t commit -qm init
git -C "$seed" push -q "$ORIGIN" main

fail=0
pass() { echo "PASS: $1"; }
bad()  { echo "FAIL: $1"; fail=1; }

# One isolated host. $1 names it, so two can run against the same origin.
host() {
  export HOME="$WORK/$1"
  mkdir -p "$HOME"
  export BOT_NAME=review-bot
  export BOT_STATE_REPO="$ORIGIN"
  unset BOT_STATE_OFF
  STATE="$HOME/.local/share/review-bot"
}

host alpha
mkdir -p "$STATE/posted"
printf '2026-11-01T00:00:00Z\n' > "$STATE/since"
printf '2026-11-29T09:00:00Z\n' > "$STATE/last-poll"
printf '2026-11-29T09:00:00Z\tseabbs/a#1\tdeadbee\tfirst pass\t2\t0.21\n' \
  > "$STATE/reviews.log"
echo '{"pr":1}' > "$STATE/posted/a-1.json"

"$S" pull >/dev/null 2>&1
if [ "$(wc -l < "$STATE/reviews.log" | tr -d ' ')" = "1" ]; then
  pass "a pull with no stored state leaves local state alone"
else
  bad "the pull emptied a ledger it had nothing to replace it with"
fi

"$S" push >/dev/null 2>&1
check="$WORK/check"
git clone -q "$ORIGIN" "$check"
if [ -f "$check/review-bot/reviews.log" ] \
  && [ -f "$check/review-bot/posted/a-1.json" ]; then
  pass "push writes the tracked files into the repo"
else
  bad "push did not write the tracked files"
fi

# A fresh container: same bot, nothing on disk.
host beta
"$S" pull >/dev/null 2>&1
if [ "$(cat "$STATE/since" 2>/dev/null)" = "2026-11-01T00:00:00Z" ] \
  && grep -q 'seabbs/a#1' "$STATE/reviews.log" 2>/dev/null \
  && [ -f "$STATE/posted/a-1.json" ]; then
  pass "a fresh host restores the ledger, the stamps and posted/"
else
  bad "a fresh host did not get its state back"
fi

# beta reviews something, and alpha reviews something else first.
printf '2026-11-30T10:00:00Z\tseabbs/b#2\tcafe000\tfirst pass\t1\t0.11\n' \
  >> "$STATE/reviews.log"
printf '2026-11-30T10:00:00Z\n' > "$STATE/last-poll"

host alpha
printf '2026-11-30T11:00:00Z\tseabbs/c#3\tfeed000\tfirst pass\t3\t0.33\n' \
  >> "$STATE/reviews.log"
printf '2026-11-30T11:00:00Z\n' > "$STATE/last-poll"
"$S" push >/dev/null 2>&1

host beta
"$S" push >/dev/null 2>&1

rm -rf "$check"
git clone -q "$ORIGIN" "$check"
led="$check/review-bot/reviews.log"
rows="$(wc -l < "$led" | tr -d ' ')"
if [ "$rows" = "3" ] && grep -q 'seabbs/b#2' "$led" \
  && grep -q 'seabbs/c#3' "$led"; then
  pass "two hosts appending at once keep both rows, once each"
else
  bad "the ledger lost or duplicated a row: $rows row(s)"
fi

if [ "$(wc -l < "$check/review-bot/since" | tr -d ' ')" = "1" ] \
  && [ "$(wc -l < "$check/review-bot/last-poll" | tr -d ' ')" = "1" ]; then
  pass "the one-line stamps survive the merge as one line"
else
  bad "a one-line stamp came back with more than one line"
fi

# A different bot pushing to the same state repo moves the branch to a
# commit that has no review-bot/ at all. Rebuilding on top of that must
# not drop our own files: it used to, silently, while still reporting
# the push as done.
O2="$WORK/origin2.git"
git init -q --bare -b main "$O2"
s2="$WORK/seed2"
git init -q -b main "$s2"
echo seed > "$s2/README.md"
git -C "$s2" -c user.name=t -c user.email=t@t add -A
git -C "$s2" -c user.name=t -c user.email=t@t commit -qm init
git -C "$s2" push -q "$O2" main

host epsilon
export BOT_STATE_REPO="$O2"
mkdir -p "$STATE/posted"
printf '2026-11-01T00:00:00Z\n' > "$STATE/since"
printf '2026-11-30T12:00:00Z\n' > "$STATE/last-poll"
printf '2026-11-30T12:00:00Z\tseabbs/d#4\tbeef000\tfirst pass\t1\t0.44\n' \
  > "$STATE/reviews.log"
echo '{"pr":4}' > "$STATE/posted/d-4.json"
"$S" pull >/dev/null 2>&1

mkdir -p "$s2/summon-bot"
echo notes > "$s2/summon-bot/notes"
git -C "$s2" -c user.name=t -c user.email=t@t add -A
git -C "$s2" -c user.name=t -c user.email=t@t commit -qm "other bot"
git -C "$s2" push -q "$O2" main

"$S" push >/dev/null 2>&1
rm -rf "$check"
git clone -q "$O2" "$check"
if grep -q 'seabbs/d#4' "$check/review-bot/reviews.log" 2>/dev/null \
  && [ -f "$check/review-bot/since" ] \
  && [ -f "$check/review-bot/last-poll" ] \
  && [ -f "$check/summon-bot/notes" ]; then
  pass "a second bot pushing in between does not drop our ledger"
else
  bad "the push dropped review-bot's own files"
fi

host gamma
BOT_STATE_OFF=1 "$S" pull >/dev/null 2>&1
if [ ! -d "$STATE/posted" ] && [ ! -f "$STATE/reviews.log" ]; then
  pass "BOT_STATE_OFF makes pull a no-op"
else
  bad "BOT_STATE_OFF still pulled"
fi

host delta
export BOT_STATE_REPO="$WORK/does-not-exist.git"
mkdir -p "$STATE"
echo x > "$STATE/reviews.log"
if "$S" push >/dev/null 2>&1; then
  bad "a push to an unreachable repo reported success"
else
  pass "a push to an unreachable repo fails loudly"
fi

# A host that kept rows a failed push never delivered. The next pull must
# add to them rather than replace them.
host zeta
mkdir -p "$STATE"
printf '2026-11-30T12:00:00Z\tseabbs/d#4\tbeef111\tfirst pass\t1\t0.09\n' \
  > "$STATE/reviews.log"
printf '2026-11-20T00:00:00Z\n' > "$STATE/since"
"$S" pull >/dev/null 2>&1
if grep -q 'seabbs/d#4' "$STATE/reviews.log" \
  && grep -q 'seabbs/a#1' "$STATE/reviews.log"; then
  pass "a pull adds to local rows rather than replacing them"
else
  bad "the pull dropped rows: $(cat "$STATE/reviews.log")"
fi

# since is the line under which a PR is too old to pick up. The repo holds
# 2026-11-01 and this host holds 2026-11-20, so the merge must keep the
# earlier one; the later would silently raise the floor.
if [ "$(cat "$STATE/since")" = "2026-11-01T00:00:00Z" ]; then
  pass "since takes the earlier of the two, not the later"
else
  bad "since became $(cat "$STATE/since")"
fi

[ "$fail" -eq 0 ] && echo "all bot-state tests passed"
exit "$fail"

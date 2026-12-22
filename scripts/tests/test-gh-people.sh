#!/usr/bin/env bash
# Checks who gh-people.sh thinks is waiting on you. gh is a stub that answers
# the author: searches with the threads below. Usage: test-gh-people.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$(dirname "$HERE")/gh-people.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/gh-people-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
[ "$1" = auth ] && { echo tok; exit 0; }
[ -n "${DOWN:-}" ] && exit 1
filter=""; prev=""
for a in "$@"; do [ "$prev" = --jq ] && filter="$a"; prev="$a"; done
f="$FIX/none"
case "$*" in
  *is:issue*) f="$FIX/issues" ;;
  *review-requested*) f="$FIX/rev" ;;
esac
jq -c "$filter" "$f"
STUB
chmod +x "$WORK/bin/gh"
export FIX="$WORK"
echo '{"data":{"search":{"nodes":[]}}}' > "$WORK/none"
jq -n --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
def c($who; $app; $day; $body): {author: {login: $who,
  __typename: (if $app then "Bot" else "User" end)},
  createdAt: (if $day == 0 then $now else "2026-01-0\($day)T00:00:00Z" end),
  body: $body};
def t($n; $cs): {__typename: "Issue", number: $n, title: "t\($n)", body: "",
  createdAt: "2026-01-01T00:00:00Z",
  author: {login: "seabbs-bot", __typename: "User"},
  repository: {nameWithOwner: "o/r"}, comments: {nodes: $cs}};
{data: {search: {nodes: [
  t(1; [c("ann"; false; 0; "what about this")]),
  t(2; [c("ann"; false; 1; "hi"), c("seabbs-bot"; false; 2; "done")]),
  t(3; [c("ann"; false; 1; "hi"), c("codecov"; true; 2; "99%")]),
  t(4; [c("ann"; false; 2; "@seabbs-bot please")]),
  t(5; [c("sbfnk-bot"; false; 2; "@seabbs hello")]),
  t(6; [c("ann"; false; 2; "ask @seabbs-other")]),
  t(7; [])]}}}' > "$WORK/issues"
jq -n '{data: {search: {nodes: [{__typename: "PullRequest", number: 8,
  title: "p", body: "", createdAt: "2026-01-01T00:00:00Z",
  author: {login: "bob", __typename: "User"},
  repository: {nameWithOwner: "o/r"}, comments: {nodes: []},
  reviews: {nodes: []}, timelineItems: {nodes: []}}]}}}' > "$WORK/rev"

export GH_PEOPLE_CACHE="$WORK/cache" PATH="$WORK/bin:$PATH"
unset GH_TOKEN
fails=0
check() {  # $1=what $2=expected $3=got
  if [ "$2" = "$3" ]; then echo "ok   $1"
  else echo "FAIL $1: wanted '$2', got '$3'"; fails=$((fails + 1)); fi
}
out="$(bash "$SCRIPT")"
kind() { awk -F'\t' -v n="$1" '$4 == n { print $1, $2 }' <<< "$out"; }
check "a person spoke last" "SAID ann" "$(kind 1)"
check "the bot has answered" "" "$(kind 2)"
check "an app after them does not hide them" "SAID ann" "$(kind 3)"
check "naming the bot counts as naming you" "@YOU ann" "$(kind 4)"
check "someone else's bot is not a person" "" "$(kind 5)"
check "a longer login is not you" "SAID ann" "$(kind 6)"
check "nobody has replied to your own thread" "" "$(kind 7)"
check "a person asks for review" "REV bob" "$(kind 8)"
check "status counts the last day only" "#[fg=#c6a0f6]gh 1 said#[default]  " \
  "$(bash "$SCRIPT" --status)"
bash "$SCRIPT" --dismiss "$(awk -F'\t' '$4 == 1 { print $8 }' <<< "$out")"
out="$(bash "$SCRIPT")"
check "a dismissed row goes" "" "$(kind 1)"
check "and only that one" "SAID ann" "$(kind 3)"
touch -t 202601010000 "$GH_PEOPLE_CACHE/rows"
out="$(DOWN=1 bash "$SCRIPT" 2>/dev/null)"
check "GitHub down: keeps the last list" "SAID ann" "$(kind 3)"
[ "$fails" -eq 0 ] && echo "all pass"
exit "$fails"

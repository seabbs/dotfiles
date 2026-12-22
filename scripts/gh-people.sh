#!/usr/bin/env bash
# gh-people.sh — people, not bots, who are waiting on you on GitHub.
#
#   gh-people.sh                 the list (asks GitHub if older than 2 min)
#   gh-people.sh --repo O/R      one repo, looking back 90 days, not 30
#   gh-people.sh --status        tmux status segment: the last day, as counts
#   gh-people.sh --dismiss KEY   hide a row until someone says more
#
# Kinds: @YOU  a person spoke last and named you or the bot
#        REV   a person asked for your review
#        SAID  a person spoke last on a thread that is yours, the bot's, or
#              one you are in
#        NEW   a person opened it in one of your orgs in the last day
#
# Works from the threads, not the inbox: one query takes seconds where the
# inbox needs a call per notification, it sees threads you have already read,
# and it covers replies to seabbs-bot. Answering, as either account, clears
# the row. Open threads only.
#
# Columns: kind, who, repo, number, title, pr|issue, time (epoch), key.
set -uo pipefail
command -v gh >/dev/null 2>&1 || PATH="/opt/homebrew/bin:$PATH"

OWNER="${TRIAGE_OWNER:-seabbs}"
BOT="${TRIAGE_BOT:-seabbs-bot}"
ORGS="${GH_PEOPLE_ORGS:-epinowcast epiforecasts EpiAware nfidd}"
DIR="${GH_PEOPLE_CACHE:-$HOME/.cache/gh-people}"
ROWS="$DIR/rows"
mkdir -p "$DIR"

age_of() {
  local m
  m=$(stat -f %m "$1" 2>/dev/null || stat -c %Y "$1" 2>/dev/null || echo 0)
  echo $(( $(date +%s) - m ))
}
days_ago() { date -v-"$1"d +%F 2>/dev/null || date -d "$1 days ago" +%F; }

# shellcheck disable=SC2016
QUERY='query($q:String!,$endCursor:String){
 search(query:$q,type:ISSUE,first:100,after:$endCursor){
  pageInfo{hasNextPage endCursor} nodes{...t}}
}
fragment t on SearchResultItem{ __typename
 ... on Issue{number title body createdAt author{login __typename}
  repository{nameWithOwner}
  comments(last:8){nodes{createdAt body author{login __typename}}}}
 ... on PullRequest{number title body createdAt author{login __typename}
  repository{nameWithOwner}
  comments(last:8){nodes{createdAt body author{login __typename}}}
  reviews(last:8){nodes{createdAt body state author{login __typename}}}
  timelineItems(last:1,itemTypes:REVIEW_REQUESTED_EVENT){
   nodes{... on ReviewRequestedEvent{createdAt}}}}
}'

# A thread is waiting when, bots aside, the last to speak was not you or your
# bot. Bots are GitHub apps and any login ending in -bot.
# shellcheck disable=SC2016
JQ='
def who: .author.login // "ghost";
def ours: who == $me or who == $bot;
def isbot: .author.__typename == "Bot" or (who | test("(-bot|\\[bot\\])$"));
def names: (.body // "") | test("@(\($me)|\($bot))($|[^-A-Za-z0-9])"; "i");
def row($kind; $ev; $t): {kind: $kind, who: ($ev | who),
  repo: $t.repository.nameWithOwner, n: $t.number,
  title: ($t.title | gsub("[\t\n\r]"; " ")),
  type: (if $t.__typename == "PullRequest" then "pr" else "issue" end),
  at: ($ev.createdAt | fromdateiso8601)};
def spoke: . as $t
  | ([.comments.nodes[]?, (.reviews.nodes[]? | select(.state != "PENDING"))]
     | map(select(ours or (isbot | not))) | sort_by(.createdAt) | last)
    as $last
  | ($last // $t) as $ev
  | select(($ev | ours or isbot) | not)
  | row(if ($ev | names) then "@YOU" else "SAID" end; $ev; $t);
def rank: {"@YOU": 0, "REV": 1, "SAID": 2, "NEW": 3}[.kind];
def nodes: .data.search.nodes[] | select(.number);
[ .[] | (select(.is == "talk") | nodes | spoke),
    (select(.is == "rev") | nodes | select(ours or isbot | not) | . as $t
      | row("REV"; {author, createdAt:
          (.timelineItems.nodes[0].createdAt // .createdAt)}; $t)),
    (select(.is == "new") | nodes | select(ours or isbot | not) | . as $t
      | row("NEW"; .; $t)) ]
| group_by([.repo, .n]) | map(min_by(rank))
| sort_by([rank, -.at])[]
| [.kind, .who, .repo, .n, .title, .type, .at,
   "said:\(.repo)#\(.n)@\(.at)"] | @tsv'

# One search, every page, tagged with which kind it is. $1=kind $2=query
ask() {
  gh api graphql --paginate -f query="$QUERY" -f q="$2" \
    --jq ". + {is: \"$1\"}" 2>/dev/null
}

# The searches run side by side: GitHub gives up on them all in one request
# after 10 seconds. Any one failing fails the lot, so a half answer never
# replaces a whole one.
fetch() {  # $1=repo or empty
  local base since orgs o apps talk dir pids="" pid ok=0
  GH_TOKEN="${GH_TOKEN:-$(gh auth token --user "$OWNER" 2>/dev/null)}"
  [ -n "$GH_TOKEN" ] || { echo "no token for $OWNER" >&2; return 1; }
  export GH_TOKEN
  if [ -n "$1" ]; then
    since=$(days_ago 90); orgs="repo:$1"
  else
    since=$(days_ago 30)
    orgs="user:$OWNER"; for o in $ORGS; do orgs="$orgs org:$o"; done
  fi
  base="is:open archived:false sort:updated-desc${1:+ repo:$1}"
  apps="-author:$OWNER -author:$BOT -author:app/dependabot"
  apps="$apps -author:app/github-actions -author:app/renovate"
  talk="$base updated:>=$since"
  dir=$(mktemp -d "${TMPDIR:-/tmp}/gh-people.XXXXXX")
  ask talk "$talk is:issue author:$OWNER author:$BOT comments:>0" > "$dir/1" &
  pids="$pids $!"
  ask talk "$talk is:pr author:$OWNER author:$BOT" > "$dir/2" &
  pids="$pids $!"
  ask talk "$talk involves:$OWNER $apps" > "$dir/3" &
  pids="$pids $!"
  ask talk "$talk involves:$BOT $apps" > "$dir/4" &
  pids="$pids $!"
  ask rev "$base is:pr draft:false review-requested:$OWNER $apps" \
    > "$dir/5" &
  pids="$pids $!"
  ask new "is:open archived:false $orgs $apps created:>=$(days_ago 1)" \
    > "$dir/6" &
  pids="$pids $!"
  for pid in $pids; do wait "$pid" || ok=1; done
  if [ "$ok" = 0 ]; then
    jq -rs --arg me "$OWNER" --arg bot "$BOT" "$JQ" "$dir"/[1-6] || ok=1
  else
    echo "GitHub did not answer" >&2
  fi
  rm -rf "$dir"
  return "$ok"
}

refresh() {
  local tmp="$ROWS.$$"
  if fetch "" > "$tmp"; then mv "$tmp" "$ROWS"; else rm -f "$tmp"; return 1; fi
}

undismissed() {
  awk -F'\t' -v f="$DIR/dismissed" '
    BEGIN { while ((getline k < f) > 0) gone[k] = 1 } !($8 in gone)' "$1"
}

case "${1:-}" in
  --status)
    # Print the last answer at once, renew it behind every 10 minutes.
    if [ -s "$ROWS" ]; then
      undismissed "$ROWS" | awk -F'\t' -v now="$(date +%s)" '
        now - $7 < 86400 { k = $1 == "@YOU" ? "SAID" : $1; n[k]++ }
        END {
          if (n["SAID"]) s = s " " n["SAID"] " said"
          if (n["REV"]) s = s " " n["REV"] " review"
          if (n["NEW"]) s = s " " n["NEW"] " new"
          if (s) printf "#[fg=#c6a0f6]gh%s#[default]  ", s }'
    fi
    if [ "$(age_of "$DIR/asked")" -ge 600 ]; then
      touch "$DIR/asked"
      refresh </dev/null >/dev/null 2>&1 &
    fi ;;
  --dismiss) [ -n "${2:-}" ] && printf '%s\n' "$2" >> "$DIR/dismissed" ;;
  --repo)
    tmp=$(mktemp "${TMPDIR:-/tmp}/gh-people.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    fetch "${2:?--repo needs owner/repo}" > "$tmp" || exit 1
    undismissed "$tmp" ;;
  --help|-h)
    awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$0" ;;
  "")
    if [ "$(age_of "$ROWS")" -ge 120 ]; then refresh || [ -e "$ROWS" ] || exit 1; fi
    undismissed "$ROWS" ;;
  *) echo "unknown option: $1" >&2; exit 2 ;;
esac

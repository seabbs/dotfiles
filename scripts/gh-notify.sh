#!/usr/bin/env bash
# gh-notify.sh — the GitHub inbox with your own bots' noise taken out,
# except where a bot is actually asking you something.
#
# gh dash cannot do this. Its notification filters are client-side and
# only understand is:, reason: and repo:, so there is no way to say "not
# this author" there. The filtering has to happen here instead.
#
#   gh-notify.sh           the inbox: muted actors dropped, asks kept
#   gh-notify.sh --asks    only the questions a muted actor is asking you
#   gh-notify.sh --muted   only what was dropped, so nothing is lost
#   gh-notify.sh --read    mark the dropped ones read, never an ask
#   gh-notify.sh --ui      sort through it: open, mark read, clear the bots
#   gh-notify.sh --tsv     the same decisions, for another program to read
#
# The tsv columns are: ask|keep|muted, actor, reason, repo, number, title,
# thread id, kind. Number and kind are empty when the subject is not an
# issue or a pull request, which is what a check suite looks like.
#
# Muting is by whoever caused the notification, not by reason. The bot's
# work arrives as reason:mention -- it @s you in its own PRs -- so a rule
# that spared mentions would spare exactly the noise it is meant to drop.
#
# A muted actor asking a question is not noise, so it survives the mute
# and is marked ASK. A question is the needs-seabbs label the worker adds
# when it is stuck, or a comment that addresses you by name and asks
# something. The label is the reliable half; the text test is there for
# anything written before the convention existed.
#
# Reads as seabbs, not seabbs-bot: notifications belong to an account, and
# the bot is usually the active gh login on this machine.

set -uo pipefail

MUTE="${GH_NOTIFY_MUTE:-seabbs-bot dependabot[bot] github-actions[bot]
codecov[bot] coderabbitai[bot]}"
OWNER="${GH_NOTIFY_OWNER:-seabbs}"
ASK_LABEL="${GH_NOTIFY_ASK_LABEL:-needs-seabbs}"

mode=list
case "${1:-}" in
  --asks)  mode=asks ;;
  --tsv)   mode=tsv ;;
  --muted) mode=muted ;;
  --read)  mode=read ;;
  --ui)    mode=ui ;;
  --done)  mode=done ;;  # DIR ID...  used by --ui
  --done-bots) mode=done-bots ;;  # DIR
  --help|-h)
    # The header block, however long it grows: comment lines after the
    # shebang, stopping at the first line that is not one.
    awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$0"
    exit 0 ;;
  "") ;;
  *) echo "unknown option: $1" >&2; exit 2 ;;
esac

GH_TOKEN="$(gh auth token --user "$OWNER" 2>/dev/null)"
[ -n "$GH_TOKEN" ] || {
  echo "no token for $OWNER; run: gh auth login" >&2
  exit 1
}
export GH_TOKEN

# Mark threads read, 8 at a time. Prints the ids that worked.
mark_read() {
  [ $# -gt 0 ] || return 0
  # shellcheck disable=SC2016
  printf '%s\n' "$@" | xargs -n1 -P8 sh -c \
    'gh api -X PATCH "notifications/threads/$0" >/dev/null 2>&1 && echo "$0"'
}

# The interactive view. DIR holds the rows and, per thread, what was last
# said, so moving about and the preview need no further calls to GitHub.
# A row leaves the list only once GitHub has marked it read.
ui_rows() {
  GH_NOTIFY_WORK="$1" "$0" --tsv | awk -F'\t' -v OFS='\t' '
    { k = $1 == "ask" ? "ASK" : $1 == "muted" ? "bot" : "";
      o = $1 == "ask" ? 0 : $1 == "keep" ? 1 : 2
      print o, sprintf("%-4s%-16.16s %-17.17s %-34.34s %s", k, $2, $3, $4,
        $6), $8, $4, $5, $7, $1 }' | sort -s -n -k1,1 | cut -f2- > "$1/rows"
}
ui_done() {
  local dir="$1"; shift
  mark_read "$@" > "$dir/gone"
  awk -F'\t' -v f="$dir/gone" '
    BEGIN { while ((getline k < f) > 0) gone[k] = 1 } !($5 in gone)' \
    "$dir/rows" > "$dir/rows.new" && mv "$dir/rows.new" "$dir/rows"
}
case "$mode" in
  done) shift; ui_done "$@"; exit 0 ;;
  done-bots)
    # shellcheck disable=SC2046
    ui_done "$2" $(awk -F'\t' '$6 == "muted" { print $5 }' "$2/rows")
    exit 0 ;;
  ui)
    dir="$(mktemp -d "${TMPDIR:-/tmp}/gh-notify-ui.XXXXXX")"
    trap 'rm -rf "$dir"' EXIT
    echo "Reading your notifications..." >&2
    ui_rows "$dir"
    [ -s "$dir/rows" ] || { echo "inbox empty"; exit 0; }
    self="$(printf '%q' "$0")"; d="$(printf '%q' "$dir")"
    sel="$(fzf --multi --no-sort --delimiter='\t' --with-nth=1 \
      --layout reverse --border --border-label ' inbox ' --prompt '  ' --header \
'Enter open  Tab select  C-d mark read  C-x mark all bots read  C-o browser' \
      --preview "cut -f2- $d/{5}" --preview-window 'down,30%,wrap' \
      --bind "ctrl-d:execute-silent($self --done $d {+5})+clear-selection+reload(cat $d/rows)" \
      --bind "ctrl-x:execute-silent($self --done-bots $d)+clear-selection+reload(cat $d/rows)" \
      --bind "ctrl-o:execute-silent(gh browse -R {3} {4})" \
      < "$dir/rows")"
    IFS=$'\037' read -r _ type repo number _ \
      <<< "$(head -1 <<< "$sel" | tr '\t' '\037')"
    [ -n "$repo" ] || exit 0
    # A check suite or release has no number to open in nvim.
    [ -n "$number" ] || { gh browse -R "$repo"; exit 0; }
    [ "$type" = pr ] && type=review
    "$(cd "$(dirname "$0")" && pwd)/octo-review.sh" "$repo" "$number" "" \
      "$type"
    exit ;;
esac

# Who caused it, and what they said, in one call. latest_comment_url is
# the comment that triggered the notification; for a thread with nothing
# on it yet it is null and the subject itself is what happened. Newlines
# are flattened so the body survives as one TSV field.
actor_and_body() {
  local url="$1"
  [ -n "$url" ] && [ "$url" != "null" ] || { printf 'unknown\t'; return; }
  gh api "$url" --jq '[(.user.login // "unknown"),
      ((.body // "") | gsub("[\n\r\t]"; " "))] | @tsv' 2>/dev/null \
    || printf 'unknown\t'
}

muted_actor() {
  local who="$1" m
  for m in $MUTE; do [ "$who" = "$m" ] && return 0; done
  return 1
}

# Addressed to you by name and asking something. The -bot guard matters:
# every one of the bot's own comments contains its own @name.
asks_owner() {
  local body="$1"
  grep -qE "@$OWNER([^-A-Za-z0-9]|\$)" <<< "$body" || return 1
  grep -q '?' <<< "$body"
}

labelled_ask() {
  gh api "$1" --jq "[.labels[].name] | index(\"$ASK_LABEL\") != null" \
    2>/dev/null | grep -q true
}

# Look every thread up first, 12 at a time: one after another, a few hundred
# threads take minutes. Each answer lands in a file named by thread id.
# GH_NOTIFY_WORK keeps those files, for the preview in --ui.
WORK="${GH_NOTIFY_WORK:-}"
if [ -z "$WORK" ]; then
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/gh-notify.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
fi
look_up() {
  local who body
  IFS=$'\t' read -r who body < <(actor_and_body "$2")
  printf '%s\t%s\n' "$who" "$body" > "$WORK/$1"
  if muted_actor "$who"; then
    if asks_owner "$body" || labelled_ask "$3"; then : > "$WORK/$1.ask"; fi
  fi
}
gh api "notifications?per_page=100" --paginate \
  --jq '.[] | [.id, .reason, .repository.full_name,
               (.subject.title[0:46]),
               (.subject.latest_comment_url // .subject.url // ""),
               (.subject.url // "")] | @tsv' > "$WORK/list" 2>/dev/null
n=0
while IFS=$'\t' read -r id _ _ _ url suburl; do
  [ -n "$id" ] || continue
  look_up "$id" "$url" "$suburl" </dev/null &
  n=$((n + 1)); [ $((n % 12)) -eq 0 ] && wait
done < "$WORK/list"
wait

kept=0; hidden=0; marked=0; asks=0; to_read=""
while IFS=$'\t' read -r id reason repo title url suburl; do
  [ -n "$id" ] || continue
  who=unknown
  IFS=$'\t' read -r who _ < "$WORK/$id"
  is_ask=false
  [ -e "$WORK/$id.ask" ] && is_ask=true

  # The thread's number and which kind of thing it is, from the subject
  # URL. Matched on the path, not on the trailing digits: a check suite
  # or a release ends in a number too, and that number is not a PR.
  case "$suburl" in
    */pulls/[0-9]*)  itype=pr;    number="${suburl##*/}" ;;
    */issues/[0-9]*) itype=issue; number="${suburl##*/}" ;;
    *)               itype="";    number="" ;;
  esac

  if muted_actor "$who" && ! $is_ask; then
    hidden=$((hidden + 1))
    case "$mode" in
      tsv) printf 'muted\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
             "$who" "$reason" "$repo" "$number" "$title" "$id" "$itype" ;;
      muted) printf '  %-16s %-34s %s\n' "$reason" "$repo" "$title" ;;
      read) to_read="$to_read $id"
        printf '  %-34s %s\n' "$repo" "$title" ;;
    esac
    continue
  fi

  $is_ask && asks=$((asks + 1))
  kept=$((kept + 1))
  case "$mode" in
    list) if $is_ask; then
            printf '  ASK %-12s %-34s %s\n' "$who" "$repo" "$title"
          else
            printf '  %-16s %-34s %s\n' "$reason" "$repo" "$title"
          fi ;;
    asks) $is_ask && \
            printf '  %-14s %-34s %s\n' "$who" "$repo" "$title" ;;
    tsv) printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
           "$($is_ask && echo ask || echo keep)" \
           "$who" "$reason" "$repo" "$number" "$title" "$id" "$itype" ;;
  esac
done < "$WORK/list"

[ "$mode" = tsv ] && exit 0
if [ "$mode" = read ]; then
  # shellcheck disable=SC2086
  marked=$(mark_read $to_read | grep -c .)
  [ "$marked" -eq "$hidden" ] \
    || printf '\n%d could not be marked read.\n' $((hidden - marked))
fi

case "$mode" in
  list)  printf '\n%d shown (%d of them asks), %d muted (%s).\n' \
           "$kept" "$asks" "$hidden" "$MUTE" ;;
  asks)  printf '\n%d asking you.\n' "$asks" ;;
  muted) printf '\n%d muted (%s), %d left alone.\n' \
           "$hidden" "$MUTE" "$kept" ;;
  read)  printf '\n%d marked read, %d left alone (asks are never read).\n' \
           "$marked" "$kept" ;;
esac

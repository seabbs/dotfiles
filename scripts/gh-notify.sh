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
# What was said in a thread is kept in ~/.cache/gh-notify until the thread
# moves on, so only new notifications cost a call. --ui opens on the last
# list it showed and brings it up to date while you read.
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
CACHE="${GH_NOTIFY_CACHE:-$HOME/.cache/gh-notify}"
# Whether a thread was checked for a question depends on who is muted, so
# answers are kept apart by those settings. Private repos' comments are in
# there too, so for your eyes only.
THREADS="$CACHE/threads-$(cksum <<< "$MUTE|$OWNER|$ASK_LABEL" | cut -d' ' -f1)"
(umask 077; mkdir -p "$THREADS")

mode=list
case "${1:-}" in
  --asks)  mode=asks ;;
  --tsv)   mode=tsv ;;
  --muted) mode=muted ;;
  --read)  mode=read ;;
  --ui)    mode=ui ;;
  --done)  mode=done ;;  # DIR ID...  used by --ui
  --done-bots) mode=done-bots ;;  # DIR
  --show)    mode=show ;;     # DIR  the rows not yet marked read
  --refresh) mode=refresh ;;  # DIR  read GitHub again, then tell fzf
  --refreshed) mode=refreshed ;;  # DIR  show it, unless rows are ticked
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

# The interactive view. DIR holds the rows, and the ids marked read since.
# They are kept apart so that a refresh finishing late cannot bring back a
# row you have dealt with. A row leaves the list only once GitHub has marked
# it read.
ui_rows() {
  "$0" --tsv > "$1/tsv" || return 1
  awk -F'\t' -v OFS='\t' '
    { k = $1 == "ask" ? "ASK" : $1 == "muted" ? "bot" : "";
      o = $1 == "ask" ? 0 : $1 == "keep" ? 1 : 2
      print o, sprintf("%-4s%-16.16s %-17.17s %-34.34s %s", k, $2, $3, $4,
        $6), $8, $4, $5, $7, $1 }' "$1/tsv" | sort -s -n -k1,1 \
    | cut -f2- > "$1/rows.new" && mv "$1/rows.new" "$1/rows"
}
ui_show() {
  awk -F'\t' -v f="$1/gone" '
    BEGIN { while ((getline k < f) > 0) gone[k] = 1 } !($5 in gone)' \
    "$1/rows"
}
ui_done() {
  local dir="$1"; shift
  mark_read "$@" >> "$dir/gone"
}
case "$mode" in
  done) shift; ui_done "$@"; exit 0 ;;
  done-bots)
    # shellcheck disable=SC2046
    ui_done "$2" $(ui_show "$2" | awk -F'\t' '$6 == "muted" { print $5 }')
    exit 0 ;;
  show) ui_show "$2"; exit 0 ;;
  refresh)
    if ui_rows "$2" 2>/dev/null; then
      printf 'transform:%q --refreshed %q' "$0" "$2"
    else
      printf 'change-border-label( inbox: could not reach GitHub, old list )'
    fi
    exit 0 ;;
  refreshed)
    # A reload unticks every row. With some ticked, leave the list be: the
    # next C-d or C-x shows the new one anyway.
    if [ "${FZF_SELECT_COUNT:-0}" -gt 0 ]; then
      printf 'change-border-label( inbox, new list after your next C-d )'
    else
      printf 'change-border-label( inbox )+reload(%q --show %q)' "$0" "$2"
    fi
    exit 0 ;;
  ui)
    dir="$(mktemp -d "${TMPDIR:-/tmp}/gh-notify-ui.XXXXXX")"
    trap 'rm -rf "$dir"' EXIT
    self="$(printf '%q' "$0")"; d="$(printf '%q' "$dir")"
    label=' inbox '; refresh=()
    if [ -s "$CACHE/rows" ]; then
      cp "$CACHE/rows" "$dir/rows"
      label=' inbox, updating... '
      refresh=(--bind "start:bg-transform($self --refresh $d)")
    else
      echo "Reading your notifications..." >&2
      ui_rows "$dir" || exit 1
      [ -s "$dir/rows" ] || { echo "inbox empty"; exit 0; }
    fi
    sel="$(fzf --multi --no-sort --track --id-nth=5 --delimiter='\t' \
      --with-nth=1 ${refresh[@]+"${refresh[@]}"} \
      --layout reverse --border --border-label "$label" --prompt '  ' --header \
'Enter open  Tab select  C-d mark read  C-x mark all bots read  C-o browser' \
      --preview "cut -f2- $(printf '%q' "$THREADS")/{5}@*" \
      --preview-window 'down,30%,wrap' \
      --bind "ctrl-d:execute-silent($self --done $d {+5})+clear-selection+reload($self --show $d)" \
      --bind "ctrl-x:execute-silent($self --done-bots $d)+clear-selection+reload($self --show $d)" \
      --bind "ctrl-o:execute-silent(gh browse -R {3} {4})" \
      < "$dir/rows")"
    (umask 077; ui_show "$dir" > "$CACHE/rows.$$") \
      && mv "$CACHE/rows.$$" "$CACHE/rows"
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
  [ -n "$url" ] && [ "$url" != "null" ] || { printf 'unknown\t\n'; return; }
  gh api "$url" --jq '[(.user.login // "unknown"),
      ((.body // "") | gsub("[\n\r\t]"; " "))] | @tsv' 2>/dev/null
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

# Prints true or false. Fails when GitHub did not answer.
labelled_ask() {
  gh api "$1" --jq "[.labels[].name] | index(\"$ASK_LABEL\") != null" \
    2>/dev/null
}

# Look the threads up first, 24 at a time: one after another, a few hundred
# take minutes. Each answer lands in a file named by thread id and the time
# the thread last moved, so an answer is reused until something new is said.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/gh-notify.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
# A lookup that failed is left out of the cache, so the next run tries again.
# So is an ask, which stops being one when its label comes off, and a thread
# that moved in the last ten minutes, whose label may still be on its way.
look_up() {
  local id="$1" at="$2" who="" body="" ask=false sure=true label
  IFS=$'\t' read -r who body < <(actor_and_body "$3")
  [ -n "$who" ] || { who=unknown; sure=false; }
  if muted_actor "$who"; then
    if asks_owner "$body"; then
      ask=true
    else
      label="$(labelled_ask "$4")" || sure=false
      [ "$label" = true ] && ask=true
    fi
  fi
  $ask && : > "$WORK/$id.ask"
  printf '%s\t%s\n' "$who" "$body" > "$WORK/$id"
  rm -f "$THREADS/$id@"*
  # The preview reads this copy, settled or not.
  if $sure && ! $ask && [[ "$at" != - && "$at" < "$settled" ]]; then
    cp "$WORK/$id" "$THREADS/$id@$at"
  else
    cp "$WORK/$id" "$THREADS/$id@again"
  fi
}
umask 077
settled="$(date -u -v-10M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null \
  || date -u -d '10 minutes ago' +%Y-%m-%dT%H:%M:%SZ)"
gh api "notifications?per_page=100" --paginate \
  --jq '.[] | [.id, .reason, .repository.full_name,
               (.subject.title[0:46]),
               (.subject.latest_comment_url // .subject.url // "-"),
               (.subject.url // "-"), (.updated_at // "-")] | @tsv' \
  > "$WORK/list" 2>/dev/null \
  || { echo "could not read your notifications from GitHub" >&2; exit 1; }
n=0
while IFS=$'\t' read -r id _ _ _ url suburl at; do
  [ -n "$id" ] || continue
  [ -e "$THREADS/$id@$at" ] && continue
  look_up "$id" "$at" "${url#-}" "${suburl#-}" </dev/null &
  n=$((n + 1)); [ $((n % 24)) -eq 0 ] && wait
done < "$WORK/list"
wait
# Answers over a month old go. A thread still in the inbox is asked again.
find "$CACHE" -type f -mtime +30 -delete 2>/dev/null

kept=0; hidden=0; marked=0; asks=0; to_read=""
while IFS=$'\t' read -r id reason repo title url suburl at; do
  [ -n "$id" ] || continue
  who=unknown
  said="$WORK/$id"; [ -e "$said" ] || said="$THREADS/$id@$at"
  IFS=$'\t' read -r who _ < "$said"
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

#!/usr/bin/env bash
# triage.sh — one popup for what actually needs you.
#
# The inbox tells you what happened. This tells you what to do about it,
# and lets you do it: Enter opens a PR straight into octo's review mode,
# so reading and answering are the same keystroke.
#
# Two ways to hand a row off rather than do it yourself: C-a opens a
# Claude session on it (prsesh for a PR, agent for a repo), and C-b asks
# seabbs-bot to take it, by commenting on the thread the way you would by
# hand. The bot's scan only claims a comment that starts a line with its
# name and was written by you, so this is that comment and nothing special.
#
#   prefix + y         the popup (tmux)
#   triage.sh          the same list, printed
#   triage.sh --list   rows only, for the popup to reload
#   triage.sh --people [R]     only people talking to you, in one repo or all:
#                              fast, and what T opens inside gh dash
#   triage.sh --ask R N TEXT   post the ask, which is what C-b does
#
# The sorting is deliberately mechanical and fast. Who caused a thing,
# whether it is labelled, whether it is yours, whether CI shouted: none of
# that needs judgement, and a popup that takes ten seconds to think is a
# popup you stop opening. gh-notify.sh --tsv makes the one judgement call
# that is not mechanical, which is whether a muted actor is asking you
# something, and this reuses that rather than guessing again.
#
# Reads as seabbs. Notifications belong to an account, and seabbs-bot is
# usually the active gh login here.

set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NOTIFY="$HERE/gh-notify.sh"
OCTO="$HERE/octo-review.sh"
TUICR="$HERE/tuicr-review.sh"
PEOPLE="$HERE/gh-people.sh"
OWNER="${TRIAGE_OWNER:-seabbs}"
BOT="${TRIAGE_BOT:-seabbs-bot}"

GH_TOKEN="$(gh auth token --user "$OWNER" 2>/dev/null)"
[ -n "$GH_TOKEN" ] || {
  echo "no token for $OWNER; run: gh auth login" >&2
  exit 1
}
export GH_TOKEN

# A row is what you see, then the fields an action needs. fzf is told to
# display only the first, so the rest ride along invisibly.
row() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "${5:-}"; }

search() {
  gh api -X GET search/issues -f q="$1 archived:false" -f per_page=50 \
    --jq '.items[] | [(.repository_url | sub("^.*/repos/"; "")),
                      .number, (.title | .[0:52]),
                      (if .pull_request then "pr" else "issue" end),
                      .user.login] | @tsv' 2>/dev/null
}

# A dependency bump is a review request in name only. They are the bulk of
# what review-requested returns and they drown everything a person asked
# for, so they get their own heading rather than a place in the queue.
# seabbs-bot is not on this list: its PRs are the work, not the noise.
is_bump_author() {
  case "$1" in
    dependabot*|renovate*|github-actions*|*-bot\[bot\]) return 0 ;;
  esac
  return 1
}

line_for() {
  # Truncating as well as padding: a long repo name would otherwise shove
  # every title out of its column and the list stops scanning as a table.
  printf '%-4s %-13.13s %-28.28s %.52s' "$1" "$2" "$3" "$4"
}

# People waiting on you, from gh-people.sh. The last column is its key, which
# is what dismissing a row needs. $1=repo or empty, $2=kinds to show.
people_rows() {
  local kind who repo number title type at key now age
  now=$(date +%s)
  while IFS=$'\t' read -r kind who repo number title type at key; do
    [ -n "$repo" ] || continue
    case " $2 " in *" $kind "*) ;; *) continue ;; esac
    age=$(( (now - at) / 3600 ))
    if [ "$age" -lt 24 ]; then age="${age}h"; else age="$((age / 24))d"; fi
    row "$(line_for "$kind" "$who" "$repo" "$(printf '%3s' "$age") $title")" \
      "$type" "$repo" "$number" "$key"
  done < <("$PEOPLE" ${1:+--repo "$1"} 2>/dev/null)
}

list_rows() {
  local notify kind who reason repo number title thread itype author
  local seen=""
  local bumps=""

  notify="$($NOTIFY --tsv 2>/dev/null)"
  # Tabs are IFS whitespace, so a run of them reads as one separator and
  # an empty column shifts every column after it along. A check suite has
  # no number, so that empty column is normal here. Split on a separator
  # that is not whitespace instead.
  notify="${notify//$'\t'/$'\037'}"

  # 1. Someone is asking you something. The one thing here that is never
  #    noise, so it leads.
  while IFS=$'\037' read -r kind who reason repo number title thread \
    itype; do
    [ "$kind" = "ask" ] || continue
    # itype, not a hardcoded pr: an ask arrives on issues as often as on
    # pull requests, and opening an issue number in octo's review mode
    # fails rather than showing you the thing you were asked about.
    row "$(line_for ASK "$who" "$repo" "$title")" \
      "$itype" "$repo" "$number" "$thread"
    [ -n "$number" ] && seen="$seen $repo#$number"
  done <<< "$notify"

  # 2. A person said something: on your threads, the bot's, or one you are
  #    in. gh-people.sh finds the open threads, read or not, and the inbox
  #    adds anything said on closed ones.
  local people ref
  people="$(people_rows "" "@YOU SAID")"
  if [ -n "$people" ]; then
    while IFS=$'\t' read -r title itype repo number thread; do
      ref="$repo#$number"
      case " $seen " in *" $ref "*) continue ;; esac
      row "$title" "$itype" "$repo" "$number" "$thread"
      seen="$seen $ref"
    done <<< "$people"
  fi
  while IFS=$'\037' read -r kind who reason repo number title thread \
    itype; do
    [ "$kind" = "keep" ] && [ -n "$number" ] || continue
    case "$who" in
      "$OWNER"|unknown|*-bot|*"[bot]") continue ;;
    esac
    # A review request is listed below, and "subscribed" is a repo you only
    # watch: people talking, but not to you.
    case "$reason" in review_requested|subscribed) continue ;; esac
    case " $seen " in *" $repo#$number "*) continue ;; esac
    row "$(line_for SAID "$who" "$repo" "$title")" \
      "$itype" "$repo" "$number" "$thread"
    seen="$seen $repo#$number"
  done <<< "$notify"

  # 3. Your review was actually requested, which the inbox buries among
  #    everything else tagged review_requested by a bot.
  while IFS=$'\t' read -r repo number title type author; do
    [ -n "$repo" ] || continue
    case " $seen " in *" $repo#$number "*) continue ;; esac
    seen="$seen $repo#$number"
    if is_bump_author "$author"; then
      bumps="$bumps$(row "$(line_for BUMP "$author" "$repo" "$title")" \
        "$type" "$repo" "$number" "")"$'\n'
      continue
    fi
    row "$(line_for REV "$author" "$repo" "$title")" \
      "$type" "$repo" "$number" ""
  done < <(search "is:open is:pr review-requested:@me")

  # 4. CI shouted. Taken from the notification feed rather than asked for
  #    per PR: the answer is already in the inbox, and a check call per
  #    open PR would cost more than everything else here put together.
  while IFS=$'\037' read -r kind who reason repo number title thread \
    itype; do
    [ "$reason" = "ci_activity" ] || continue
    # A check suite carries no pull request number, so the row is there to
    # be seen and dismissed and the action fields stay empty. Passing the
    # check suite id as a number would open someone else's pull request.
    if [ -n "$number" ]; then
      case " $seen " in *" $repo#$number "*) continue ;; esac
      seen="$seen $repo#$number"
    fi
    row "$(line_for CI "$who" "$repo" "$title")" \
      "$itype" "$repo" "$number" "$thread"
  done <<< "$notify"

  # 5. Yours and the bot's, open and not otherwise listed. Not work, but
  #    the thing you forget: a PR of your own sitting unmerged. Repeated
  #    author: qualifiers are OR-ed by the search API, so one call covers
  #    both. Checked against it: 12 and 82 came back as 94.
  echo -e "───  your open PRs\t\t\t\t"
  while IFS=$'\t' read -r repo number title type author; do
    [ -n "$repo" ] || continue
    case " $seen " in *" $repo#$number "*) continue ;; esac
    row "$(line_for PR "$author" "$repo" "$title")" \
      "$type" "$repo" "$number" ""
  done < <(search "is:open is:pr author:$OWNER author:$BOT")

  if [ -n "$bumps" ]; then
    echo -e "───  dependency bumps\t\t\t\t"
    printf '%s' "$bumps"
  fi
}

open_item() {
  local type="$1" repo="$2" number="$3" mode=review
  [ -n "$repo" ] && [ -n "$number" ] || return 0
  [ "$type" = "issue" ] && mode=issue
  exec "$OCTO" "$repo" "$number" "" "$mode"
}

# Hand the thread to seabbs-bot. Nothing clever: the comment is posted as
# you, and the bot's scan picks it up on its next run because it starts a
# line with the bot's name. Public repos mean a public comment, so it says
# what it will post before posting it.
delegate() {
  local repo="$1" number="$2" what="$3"
  [ -n "$repo" ] && [ -n "$number" ] || return 0
  if [ -z "$what" ]; then
    echo "nothing asked, so nothing posted" >&2
    return 1
  fi
  if gh issue comment "$number" -R "$repo" \
    --body "@$BOT $what" >/dev/null 2>&1; then
    echo "asked $BOT on $repo#$number: $what"
    return 0
  fi
  echo "could not comment on $repo#$number" >&2
  return 1
}

# Open a Claude session on it. prsesh for a PR, since it checks the branch
# out and lays the window out; agent for anything else, which lands in the
# repo itself.
dispatch_agent() {
  local type="$1" repo="$2" number="$3"
  [ -n "$repo" ] || return 0
  if [ "$type" = "pr" ] && [ -n "$number" ]; then
    exec zsh -ic "prsesh $repo $number"
  fi
  exec zsh -ic "agent $repo"
}

case "${1:-}" in
  --list) list_rows; exit 0 ;;
  --dismiss)
    # A row from gh-people.sh is hidden until someone says more. One from the
    # inbox is marked read. The rest carry neither, so nothing happens.
    case "${2:-}" in
      said:*) "$PEOPLE" --dismiss "$2"; exit 0 ;;
    esac
    [ -n "${2:-}" ] && gh api -X PATCH "notifications/threads/$2" \
      >/dev/null 2>&1
    exit 0 ;;
  --open) shift; open_item "$@"; exit 0 ;;
  --ask) shift; delegate "$@"; exit $? ;;
  --help|-h)
    awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$0"
    exit 0 ;;
esac

LIST="--list"
LABEL=" needs you "
SCOPE=""
KINDS="@YOU REV SAID NEW"
case "${1:-}" in
  --people-list) people_rows "${2:-}" "$KINDS"; exit 0 ;;
  --people)
    SCOPE="${2:-}"
    LIST="--people-list $SCOPE"
    LABEL=" talking to you${SCOPE:+ in $SCOPE} "
    rows="$(people_rows "$SCOPE" "$KINDS")" ;;
  *) rows="$(list_rows)" ;;
esac
if [ -z "$(printf '%s' "$rows" | tr -d '[:space:]')" ]; then
  echo "nothing waiting on you${SCOPE:+ in $SCOPE}"
  # Inside gh dash the screen comes straight back, so give it time to be read.
  [ -n "${GHD_CLIENT:-}" ] && { read -r -t 3 -n 1 _ || true; }
  exit 0
fi

# Outside tmux there is nothing to pop up into, so just print it.
if [ -z "${TMUX:-}" ] && [ -z "${TRIAGE_FORCE_FZF:-}" ]; then
  cut -d$'\t' -f1 <<< "$rows"
  exit 0
fi

# Quoted for the shell fzf runs these in, so a dotfiles path with a space
# in it does not break reload and dismiss.
SELF="$(printf '%q' "$0")"

sel="$(fzf --ansi --no-sort --delimiter='\t' --with-nth=1 \
  --border-label "$LABEL" --prompt '  ' \
  --header \
    'Enter=octo  C-t=tuicr  C-a=agent  C-b=ask bot  C-d=dismiss  C-r=reload' \
  --bind "ctrl-d:execute-silent($SELF --dismiss {5})+reload($SELF $LIST)" \
  --bind "ctrl-r:reload($SELF $LIST)" \
  --expect=ctrl-t,ctrl-a,ctrl-b <<< "$rows")"

key="$(sed -n '1p' <<< "$sel")"
line="$(sed -n '2p' <<< "$sel")"
[ -n "$line" ] || exit 0

# Tabs are IFS whitespace, so a run of them reads as one separator and an
# empty field would shift every field after it along. Split on a
# separator that is not whitespace instead.
IFS=$'\037' read -r _ type repo number _ <<< "${line//$'\t'/$'\037'}"
[ -n "$repo" ] || exit 0

case "$key" in
  ctrl-t) exec "$TUICR" "$repo" "$number" ;;
  ctrl-a) dispatch_agent "$type" "$repo" "$number" ;;
  ctrl-b)
    # Still inside the popup: fzf has gone, so the prompt gets the whole
    # width and is editable, rather than being squeezed into a picker.
    printf 'ask %s to do what on %s#%s?\n> ' "$BOT" "$repo" "$number"
    IFS= read -r what
    # display-popup -E closes the moment this exits, which would take the
    # answer with it. Pause only on failure, so a posted comment does not
    # cost a keystroke and a failed one is not mistaken for a posted one.
    delegate "$repo" "$number" "$what" || read -r -t 10 -n 1 _ || true
    ;;
  *) open_item "$type" "$repo" "$number" ;;
esac

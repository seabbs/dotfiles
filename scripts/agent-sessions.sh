#!/bin/bash
# agent-sessions.sh — tmux popup: watch, answer and switch to AI CLI agents
# The list puts agents that need you first and refreshes itself. Beside it is
# the selected agent's live screen, its branch and what you last asked it.
# Reads state from ~/.agent/session-monitor/
#
# Usage:
#   agent-sessions.sh            interactive fzf picker
#   agent-sessions.sh --list     list sessions (for scripting)
#   agent-sessions.sh --count    count active sessions
#   agent-sessions.sh --status   tmux status bar segment
#   agent-sessions.sh --clean    remove stale entries
#   agent-sessions.sh --switch ID  switch to session by ID
#   agent-sessions.sh --peek ID    facts and current screen of a session
#   agent-sessions.sh --send ID B64  type a base64 message into a session
#
# --list takes a filter: a state, "needs" (your move) or "live" (not stale),
# then an agent: claude, agy, pi or all.

STATUS_DIR="$HOME/.agent/session-monitor"

# Remote hub hosts to span (space-separated ssh aliases), overridable via env.
HUB_HOSTS="${HUB_HOSTS:-archie}"
HOST_STATE="$HOME/.cache/agent-host"
AGENT_STATE="$HOME/.cache/agent-tool"
mkdir -p "$HOME/.cache" 2>/dev/null
RA='~/code/seabbs/dotfiles/scripts/agent-sessions.sh'
host_scope() { cat "$HOST_STATE" 2>/dev/null || echo all; }
agent_scope() { cat "$AGENT_STATE" 2>/dev/null || echo all; }
SELF_HOST="$(hostname -s)"
self_host() { printf '%s' "$SELF_HOST"; }
# Cache a remote command's output (instant), refresh in background. See
# sessionizer.sh for the rationale.
CACHE_DIR="$HOME/.cache/sessionizer"
mkdir -p "$CACHE_DIR" 2>/dev/null
remote_cached() {
  # The script is sent over rather than run from the host's own checkout, so
  # both ends always speak the same version.
  local host="$1" key="$2"; shift 2
  local cache="$CACHE_DIR/$host-$key" lock
  [ -f "$cache" ] && cat "$cache"
  lock="$cache.lock"
  # Steal a stale lock: a refresh killed mid-flight (popup closed, SIGKILL)
  # leaves the lock dir behind, blocking every later refresh forever. Expire
  # any lock older than 30s so the cache self-heals (cross-platform stat).
  if [ -d "$lock" ]; then
    local lmt
    lmt=$(stat -c %Y "$lock" 2>/dev/null || stat -f %m "$lock" 2>/dev/null || echo 0)
    [ "$(( $(date +%s) - lmt ))" -ge 30 ] && rmdir "$lock" 2>/dev/null
  fi
  if mkdir "$lock" 2>/dev/null; then
    # Bound the refresh: a degraded link must not hang holding the lock and
    # block every later refresh. ServerAlive kills a dead connection quickly.
    ( ssh -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 \
        "$host" "bash -s -- $*" <"$0" >"$cache.tmp" 2>/dev/null && mv "$cache.tmp" "$cache"
      rm -f "$cache.tmp"; rmdir "$lock" ) >/dev/null 2>&1 &
  fi
}
remote_hubs() {
  local h
  for h in $HUB_HOSTS; do [ "$h" != "$(self_host)" ] && echo "$h"; done
}
# Mark a local session as a dormant hub gateway (passthrough + hidden bar).
flag_hub() {
  # Prefix stays active so prefix+f/a here run the HOME finder (hub sessions
  # are mac tmux sessions); status off hides the outer bar.
  tmux set-option -t "$1" @hub 1
  tmux set-option -t "$1" status off
}

# Agents merged across home + hub hosts, tagged [home]/[hub], scope-aware.
list_hosts() {
  local filter="${1:-}" tool="${2:-$(agent_scope)}" scope h badge=""
  scope="$(host_scope)"
  case "$tool" in
    claude) badge='[C]' ;;
    agy)    badge='[A]' ;;
    pi)     badge='[P]' ;;
  esac
  {
    if [ "$scope" = "all" ] || [ "$scope" = "home" ]; then
      list_sessions "$filter" | sed 's/^/[home] /'
    fi
    for h in $(remote_hubs); do
      if [ "$scope" = "all" ] || [ "$scope" = "$h" ]; then
        remote_cached "$h" "agents-${filter:-all}" --list $filter \
          | sed "s/^/[$h] /"
      fi
    done
  } | if [ -n "$badge" ]; then
    awk -F'\t' -v b="$badge" 'index($1, b)'
  else cat; fi
}

# What a recorded state means now. The record is only as good as the last hook
# that fired: an agent killed mid-turn says "running" for ever. So it is stale
# when its pane has gone, now belongs to another session or is back at a shell,
# or after silence for RUN_MAX while running (12h, longer than any one tool
# call should take) or a day otherwise. Outside tmux there is no pane to check,
# so running lasts 4h, and agy there is a subagent, not a session.
RUN_MAX="${AGENT_RUN_MAX:-43200}"
list_panes() {
  tmux list-panes -a -F '#{pane_id}|#{session_name}|#{pane_current_command}' \
    2>/dev/null
}
pane_lost() {  # age pane panes session
  local line sess cmd
  [ -n "$2" ] && [ -n "$3" ] || return 1
  line=$(printf '%s\n' "$3" | awk -F'|' -v p="$2" '$1 == p { print; exit }')
  [ -n "$line" ] || return 0
  IFS='|' read -r _ sess cmd <<< "$line"
  [ -n "$4" ] && [ "$sess" != "$4" ] && return 0
  case "$cmd" in
    zsh|-zsh|bash|-bash|fish|-fish) [ "$1" -gt 60 ] && return 0 ;;
  esac
  return 1
}
real_state() {  # state age pane panes session agent
  local max=86400
  if [ "$1" = running ]; then
    max="$RUN_MAX"; [ -n "$3" ] || max=14400
  fi
  if [ "$2" -gt "$max" ] || pane_lost "$2" "$3" "$4" "$5"; then
    echo stale
  elif [ "$6" = agy ] && [ -z "$3" ] && [ -n "$4" ]; then
    echo stale
  else
    echo "$1"
  fi
}

clean_stale() {
  [ -d "$STATUS_DIR" ] || return 0
  local files
  files=("$STATUS_DIR"/*.json)
  [ -f "${files[0]}" ] || return 0
  local panes now
  now=$(date +%s)
  panes=$(list_panes)
  while IFS=$'\037' read -r filepath pane ts updated; do
    pane_lost $(( now - ${updated:-0} )) "$pane" "$panes" "$ts" \
      && rm -f "$filepath"
  done < <(
    jq -r '[input_filename, .tmux_pane // "", .tmux_session // "", .updated]
           | map(tostring) | join("\u001f")' "${files[@]}"
  )
}

list_sessions() {
  local filter="${1:-}" tool="${2:-all}"
  [ -d "$STATUS_DIR" ] || return 0
  local files
  files=("$STATUS_DIR"/*.json)
  [ -f "${files[0]}" ] || return 0
  local now panes
  now=$(date +%s)
  panes=$(list_panes)

  # Single jq call reads every session file in one fork.
  jq -r '[input_filename, .state, .project, .tmux_session // "",
          .tmux_window // "", .updated,
          .tmux_pane // "", .agent // "claude"]
         | map(tostring | gsub("[\\t\\n\u001f]"; " ")) | join("\u001f")' \
    "${files[@]}" |
  while IFS=$'\037' read -r filepath state project ts tw updated pane_id agent; do
    [ "$tool" = all ] || [ "$agent" = "$tool" ] || continue
    local sid age age_str
    sid=$(basename "$filepath" .json)
    age=$(( now - updated ))

    state=$(real_state "$state" "$age" "$pane_id" "$panes" "$ts" "$agent")

    case "$filter" in
      ""|"$state") ;;
      live) [ "$state" != stale ] || continue ;;
      needs)
        case "$state" in permission|waiting|idle) ;; *) continue ;; esac ;;
      *) continue ;;
    esac

    # State indicator
    local icon
    case "$state" in
      running)    icon="●" ;;
      waiting)    icon="◐" ;;
      idle)       icon="○" ;;
      permission) icon="▲" ;;
      stale)      icon="✗" ;;
      *)          icon="?" ;;
    esac

    # Age since last update
    if [ "$age" -lt 60 ]; then
      age_str="${age}s"
    elif [ "$age" -lt 3600 ]; then
      age_str="$(( age / 60 ))m"
    elif [ "$age" -lt 172800 ]; then
      age_str="$(( age / 3600 ))h"
    else
      age_str="$(( age / 86400 ))d"
    fi

    # Tmux location
    local location="—"
    if [ -n "$ts" ] && [ "$ts" != "" ]; then
      location="$ts:$tw"
    fi

    # Agent label
    local agent_label
    case "$agent" in
      claude) agent_label="C" ;;
      agy)    agent_label="A" ;;
      pi)     agent_label="P" ;;
      *)      agent_label="?" ;;
    esac

    # Sort: your move first (permission > waiting > idle) > running > stale
    # Within same state, sort by recency (most recent first)
    local sort_key
    case "$state" in
      permission) sort_key=1 ;;
      waiting)    sort_key=2 ;;
      idle)       sort_key=3 ;;
      running)    sort_key=4 ;;
      stale)      sort_key=5 ;;
      *)          sort_key=9 ;;
    esac

    # Pad updated to fixed width for secondary sort (descending)
    local inv_updated=$(( 9999999999 - updated ))

    printf "%d\t%010d\t%s [%s] %-10s\t%-26.26s\t%-15s\t%s\t%s\n" \
      "$sort_key" "$inv_updated" "$icon" "$agent_label" "$state" \
      "$project" "$location" "$age_str" "$sid"
  done | sort -t$'\t' -k1,1n -k2,2n | cut -f3-
}

count_sessions() {
  [ -d "$STATUS_DIR" ] || { echo 0; return; }
  local files
  files=("$STATUS_DIR"/*.json)
  [ -f "${files[0]}" ] || { echo 0; return; }
  local count=0 permission=0
  while read -r state; do
    count=$(( count + 1 ))
    [ "$state" = "permission" ] && permission=$(( permission + 1 ))
  done < <(jq -r '.state' "${files[@]}")
  if [ "$permission" -gt 0 ]; then
    printf "%d (▲%d)" "$count" "$permission"
  else
    printf "%d" "$count"
  fi
}

switch_to() {
  local sid="$1"
  local f="$STATUS_DIR/$sid.json"
  [ -f "$f" ] || exit 1

  local pane ts tw
  IFS=$'\t' read -r pane ts tw < <(
    jq -r '[.tmux_pane, .tmux_session, .tmux_window] | @tsv' "$f"
  )

  [ -z "$ts" ] && exit 1
  tmux switch-client -t "=$ts"
  tmux select-window -t "=$ts:$tw"
  tmux select-pane -t "$pane"
}

# One agent's share of the status bar: its letter, then counts by state.
fmt_agent_status() {  # letter colour permission running waiting idle
  [ $(( $3 + $4 + $5 + $6 )) -gt 0 ] || return 0
  local seg="#[fg=$2,bold]$1#[default]"
  [ "$3" -gt 0 ] && seg="$seg #[fg=#f7768e,bold]▲$3"
  [ "$4" -gt 0 ] && seg="$seg #[fg=#9ece6a]●$4"
  [ "$5" -gt 0 ] && seg="$seg #[fg=#a9b1d6]◐$5"
  [ "$6" -gt 0 ] && seg="$seg #[fg=#565f89]○$6"
  printf '%s#[default]' "$seg"
}

status_bar() {
  [ -d "$STATUS_DIR" ] || return 0
  local files
  files=("$STATUS_DIR"/*.json)
  [ -f "${files[0]}" ] || return 0
  local now panes
  now=$(date +%s)
  panes=$(list_panes)
  local c="" a="" p="" mark
  while IFS=$'\037' read -r state updated pane_id ts agent; do
    state=$(real_state "$state" $(( now - updated )) "$pane_id" "$panes" \
      "$ts" "$agent")
    case "$state" in
      permission) mark=1 ;; running) mark=2 ;;
      waiting) mark=3 ;; idle) mark=4 ;; *) continue ;;
    esac
    case "$agent" in agy) a="$a$mark" ;; pi) p="$p$mark" ;; *) c="$c$mark" ;; esac
  done < <(
    jq -r '[.state, .updated, .tmux_pane // "", .tmux_session // "",
            .agent // "claude"] | map(tostring) | join("\u001f")' \
      "${files[@]}"
  )
  local out="" row tag colour marks seg i n counts
  for row in "C #7dcfff $c" "A #bb9af7 $a" "P #e0af68 $p"; do
    read -r tag colour marks <<< "$row"
    counts=()
    for i in 1 2 3 4; do n="${marks//[!$i]/}"; counts+=("${#n}"); done
    seg=$(fmt_agent_status "$tag" "$colour" "${counts[@]}")
    [ -n "$seg" ] && out="${out:+$out }$seg"
  done
  printf '%s' "$out"
}

purge_stale() {
  [ -d "$STATUS_DIR" ] || return 0
  local files
  files=("$STATUS_DIR"/*.json)
  [ -f "${files[0]}" ] || {
    printf "Purged 0 stale session(s)\n"; return 0;
  }
  local now panes count=0
  now=$(date +%s)
  panes=$(list_panes)
  while IFS=$'\037' read -r filepath pane state updated ts agent; do
    if [ "$(real_state "$state" $(( now - updated )) "$pane" "$panes" \
        "$ts" "$agent")" \
        = stale ]; then
      rm -f "$filepath"
      count=$(( count + 1 ))
    fi
  done < <(
    jq -r '[input_filename, .tmux_pane // "",
            .state, .updated, .tmux_session // "", .agent // "claude"]
           | map(tostring) | join("\u001f")' "${files[@]}"
  )
  printf "Purged %d stale session(s)\n" "$count"
}

# Facts about a session, then its screen as it is now.
peek() {
  local f="$STATUS_DIR/$1.json" pane cwd state updated ts agent now shown
  [ -f "$f" ] || { echo "This session has ended."; return; }
  IFS=$'\037' read -r pane cwd state updated ts agent < <(
    jq -r '[.tmux_pane // "", .cwd, .state, .updated,
            .tmux_session // "", .agent // "claude"]
           | map(tostring) | join("\u001f")' "$f"
  )
  now=$(date +%s)
  shown=$(real_state "$state" $(( now - updated )) "$pane" \
    "$(list_panes)" "$ts" "$agent")
  case "$shown" in
    permission) shown="wants your permission" ;;
    waiting|idle) shown="has finished, your move" ;;
    stale) shown="stale: its pane has gone or it has been silent for long" ;;
  esac
  printf '\033[1m%s\033[0m  %s\n' "$shown" "${cwd/#$HOME/~}"
  local branch dirty asked log
  branch=$(git -C "$cwd" branch --show-current 2>/dev/null)
  if [ -n "$branch" ]; then
    dirty=$(git --no-optional-locks -C "$cwd" status --porcelain 2>/dev/null \
      | wc -l | tr -d ' ')
    printf '\033[2mbranch\033[0m %s' "$branch"
    [ "$dirty" -gt 0 ] && printf '  \033[33m%s uncommitted\033[0m' "$dirty"
    printf '\n'
  fi
  for log in "$HOME"/.claude/projects/*/"$1".jsonl; do
    [ -f "$log" ] || continue
    # The last thing typed: string content that is not a hook or command tag.
    asked=$(tail -c 3000000 "$log" | jq -rR 'fromjson? | select(
        .type == "user" and (.isMeta | not) and (.isSidechain | not))
      | .message.content
      | if type == "string" then . else
          (map(select(.type == "text") | .text) | join(" ")) end
      | select(test("^\\s*(<|\\[Request|This session is being|$)") | not)
      | gsub("\\s+"; " ") | .[0:300]' 2>/dev/null | tail -n 1)
    [ -n "$asked" ] && printf '\033[2masked\033[0m  %s\n' "$asked"
    break
  done
  [ -n "$pane" ] || { echo; echo "Not in tmux, so there is no screen to show."
                      return; }
  # The mark live-preview.pl splits on: header above, screen below.
  printf '\036\n'
  tmux capture-pane -ep -t "$pane" 2>/dev/null
}

# Keep a peek up to date until fzf closes it. One ssh for a remote session.
watch_peek() {
  while peek "$1" && printf '\f'; do sleep 2; done
}

# The conversation of a Claude session, to scroll through. Claude draws full
# screen, so tmux keeps no history of it. Others give what tmux kept.
read_session() {
  local f="$STATUS_DIR/$1.json" log pane
  for log in "$HOME"/.claude/projects/*/"$1".jsonl; do
    [ -f "$log" ] || continue
    tail -c 30000000 "$log" | jq -rR 'fromjson? | select(
        (.type == "user" or .type == "assistant")
        and (.isMeta | not) and (.isSidechain | not)
        and (.isCompactSummary | not))
      | .type as $who | .message.content
      | if type == "string" then [{type: "text", text: .}] else . end
      | .[]
      | if .type == "text" and $who == "user" then
          select(.text | test("^\\s*(<|$)") | not)
          | "\n\u001b[1;34m❯ " + (.text | gsub("\n"; "\n  ")) + "\u001b[0m\n"
        elif .type == "text" then .text + "\n"
        elif .type == "tool_use" then
          "\u001b[2m· " + .name + "  " + ((.input.description
            // .input.file_path // .input.command // .input.pattern // "")
            | tostring | gsub("\\s+"; " ") | .[0:140]) + "\u001b[0m"
        else empty end'
    return
  done
  pane=$(jq -r '.tmux_pane // empty' "$f" 2>/dev/null)
  [ -n "$pane" ] || { echo "Nothing kept for this session."; return; }
  tmux capture-pane -ep -S -20000 -t "$pane"
}

# The agent of a tmux session, or of one of its windows: the one on show,
# then the one heard from last. $1=session $2=window index (optional).
find_agent() {
  local panes all now f pane state updated agent win active shown
  panes=$(tmux list-panes -s -t "=$1" \
    -F '#{pane_id} #{window_index} #{window_active}' 2>/dev/null)
  all=$(list_panes); now=$(date +%s)
  for f in "$STATUS_DIR"/*.json; do
    [ -f "$f" ] || continue
    IFS=$'\037' read -r pane state updated agent < <(
      jq -r '[.tmux_pane // "", .state, .updated, .agent // "claude"]
             | map(tostring) | join("\u001f")' "$f")
    [ -n "$pane" ] || continue
    read -r win active < <(awk -v p="$pane" '$1 == p { print $2, $3 }' \
      <<< "$panes") || continue
    [ -n "${2:-}" ] && [ "$win" != "$2" ] && continue
    shown=$(real_state "$state" $(( now - updated )) "$pane" "$all" "" "$agent")
    [ "$shown" = stale ] && continue
    printf '%s %s %s\n' "$active" "$updated" "$(basename "$f" .json)"
  done | sort -k1,1nr -k2,2nr | awk 'NR == 1 { print $3 }'
}

# Type a message into an agent. Refused unless an agent is there to read it:
# the same keys would run as a command in a shell, or answer a permission
# prompt.
send_to() {
  local f="$STATUS_DIR/$1.json" text pane state updated ts agent shown cmd
  text=$(printf '%s' "$2" | base64 --decode 2>/dev/null)
  [ -n "$text" ] || { echo "nothing to send"; return 1; }
  [ -f "$f" ] || { echo "that session has ended"; return 1; }
  IFS=$'\037' read -r pane state updated ts agent < <(
    jq -r '[.tmux_pane // "", .state, .updated,
            .tmux_session // "", .agent // "claude"]
           | map(tostring) | join("\u001f")' "$f"
  )
  [ -n "$pane" ] || { echo "that session is not in tmux"; return 1; }
  shown=$(real_state "$state" $(( $(date +%s) - updated )) "$pane" \
    "$(list_panes)" "$ts" "$agent")
  case "$shown" in
    stale) echo "that session is stale"; return 1 ;;
    permission) echo "it is asking for permission: open it to answer"
                return 1 ;;
  esac
  cmd=$(tmux display-message -p -t "$pane" '#{pane_current_command}')
  case "$cmd" in
    ""|*sh|*vim|less|ssh|mosh*)
      echo "its pane is running ${cmd:-nothing}, not an agent"; return 1 ;;
  esac
  tmux send-keys -t "$pane" -l -- "$text" && sleep 0.3 \
    && tmux send-keys -t "$pane" Enter && echo "sent"
}

# The host tag and session id of a picker row.
row_host() { printf '%s' "$1" | sed -E 's/^\[([^]]+)\].*/\1/'; }
row_sid() { printf '%s' "$1" | awk -F'\t' '{print $NF}'; }

# Run a sub-command where the session lives.
on_host() {
  local host="$1"; shift
  if [ "$host" = home ]; then "$0" "$@"; else
    ssh -o ConnectTimeout=8 -o ServerAliveInterval=5 \
      -o ServerAliveCountMax=2 "$host" "bash -s -- $*" <"$0"
  fi
}

ask_and_send() {
  local text
  printf '\n  Message for %s (empty cancels)\n\n  > ' \
    "$(printf '%s' "$1" | cut -f2 | sed 's/ *$//')"
  IFS= read -r text
  [ -n "$text" ] || return 0
  on_host "$(row_host "$1")" --send "$(row_sid "$1")" \
    "$(printf '%s' "$text" | base64 | tr -d '\n')"
  sleep 1
}

# Word wrap where this less has it.
pager() {
  local wrap=""
  less --help 2>/dev/null | grep -q -- '--wordwrap' && wrap=--wordwrap
  less -R $wrap +G -PM'q back  / search  g top  G end  %pB\%'
}
read_row() { on_host "$(row_host "$1")" --read "$(row_sid "$1")" | pager; }

# The same two for a tmux session, for the project picker.
# $1=say or read $2=host $3=session $4=window index (optional).
for_session() {
  local sid row
  sid=$(on_host "$2" --find "$3" "${4:-}")
  if [ -z "$sid" ]; then
    printf '\n  No agent is running in %s%s.\n' "$3" "${4:+ window $4}"
    sleep 1.5; return 0
  fi
  row=$(printf '[%s]\t%s\t%s' "$2" "$3${4:+:$4}" "$sid")
  if [ "$1" = say ]; then ask_and_send "$row"; else read_row "$row"; fi
}

FILTER_STATE="$HOME/.cache/agent-filter"
picker_rows() { list_hosts "$(cat "$FILTER_STATE" 2>/dev/null || echo live)"; }

KEYS1='Enter open  C-s message  C-v read  C-y needs you  C-o running  C-a live'
KEYS2='C-x stale  C-d purge stale  C-r host  C-t claude/agy  C-/ hide screen'
# The header: how things stand, then the keys.
tally() {
  list_hosts | awk -F'\t' '
    $1 ~ /permission|waiting|idle/ { y++ } $1 ~ /running/ { r++ }
    $1 ~ /stale/ { s++ }
    END { printf "%d need you · %d running · %d stale\n", y, r, s }'
  printf '%s\n%s' "$KEYS1" "$KEYS2"
}

# The picker's timer: new rows and header, or nothing when only ages changed.
ROWS_SHOWN="$HOME/.cache/agent-rows"
tick() {
  local new="$ROWS_SHOWN.$$" old
  picker_rows > "$new"
  # A reload redraws the preview, so an age ticking over waits for 30 seconds.
  old=$(( $(date +%s) - $(stat -c %Y "$ROWS_SHOWN" 2>/dev/null \
    || stat -f %m "$ROWS_SHOWN" 2>/dev/null || echo 0) ))
  if [ "$old" -lt 30 ] && [ "$(cut -f1-3,5 "$new")" = \
    "$(cut -f1-3,5 "$ROWS_SHOWN" 2>/dev/null)" ]; then
    rm -f "$new"; return
  fi
  mv "$new" "$ROWS_SHOWN"
  printf 'reload-sync(cat %s)+change-header:%s' "$ROWS_SHOWN" "$(tally)"
}

# Sub-commands
case "${1:-}" in
  --list)   list_sessions "${2:-}" "${3:-all}"; exit 0 ;;
  --peek)   peek "$2"; exit 0 ;;
  --watch-peek) watch_peek "$2"; exit 0 ;;
  --send)   send_to "$2" "$3"; exit $? ;;
  --row-peek) on_host "$(row_host "$2")" --watch-peek "$(row_sid "$2")" \
                | "$(dirname "$0")/live-preview.pl" "agent-$(row_sid "$2")"
              exit 0 ;;
  --row-send) ask_and_send "$2"; exit 0 ;;
  --read)   read_session "$2"; exit 0 ;;
  --row-read) read_row "$2"; exit 0 ;;
  --find)   find_agent "$2" "${3:-}"; exit 0 ;;
  --session) shift; for_session "$@"; exit 0 ;;
  --tick)   tick; exit 0 ;;
  --rows)   picker_rows; exit 0 ;;
  --filter) echo "$2" > "$FILTER_STATE"; exit 0 ;;
  --tally)  tally; exit 0 ;;
  --list-hosts) list_hosts "${2:-}" "${3:-}"; exit 0 ;;
  --cycle-host)
    cur="$(host_scope)"
    order=(all home $(remote_hubs))
    n=all
    for i in "${!order[@]}"; do
      [ "${order[$i]}" = "$cur" ] && \
        n="${order[$(( (i + 1) % ${#order[@]} ))]}" && break
    done
    echo "$n" > "$HOST_STATE"
    printf 'change-prompt(%s/%s ❯ )+reload(%s --rows)' \
      "$n" "$(agent_scope)" "$0"
    exit 0
    ;;
  --cycle-agent)
    case "$(agent_scope)" in
      all) n=claude ;; claude) n=agy ;; *) n=all ;;
    esac
    echo "$n" > "$AGENT_STATE"
    printf 'change-prompt(%s/%s ❯ )+reload(%s --rows)' \
      "$(host_scope)" "$n" "$0"
    exit 0
    ;;
  --count)  count_sessions; exit 0 ;;
  --status) status_bar; exit 0 ;;
  --clean)  clean_stale; exit 0 ;;
  --purge)
    # Purge stale agents locally and on every hub, then refresh each hub's
    # cache so the purged entries disappear from the picker immediately.
    purge_stale
    for _h in $(remote_hubs); do
      ssh "$_h" "bash -s -- --purge" <"$0" 2>/dev/null
      rm -f "$CACHE_DIR/$_h"-agents-* 2>/dev/null
      for _f in "" live; do
        ssh "$_h" "bash -s -- --list $_f" <"$0" \
          >"$CACHE_DIR/$_h-agents-${_f:-all}" 2>/dev/null
      done
    done
    exit 0
    ;;
  --switch) switch_to "$2"; exit 0 ;;
  --target)
    [ -f "$STATUS_DIR/$2.json" ] \
      && jq -r '.tmux_session // empty' "$STATUS_DIR/$2.json"
    exit 0
    ;;
esac

# Interactive: clean stale, then fzf picker
clean_stale

echo all > "$HOST_STATE"
echo all > "$AGENT_STATE"
echo live > "$FILTER_STATE"

if [ -z "$(list_hosts)" ]; then
  printf "\n  No active agent sessions.\n"
  printf "  Sessions are tracked via CLI agent hooks.\n\n"
  read -r -n 1
  exit 0
fi

# The list renews itself every 5 seconds. Tracked by session id, so the cursor
# stays on an agent when it moves up or down.
picker_rows > "$ROWS_SHOWN"
selected=$(fzf < "$ROWS_SHOWN" \
  --no-sort --track --id-nth=-1 \
  --delimiter=$'\t' \
  --with-nth=1..4 \
  --border-label ' agents ' \
  --prompt ' live  ' \
  --header "$(tally)" \
  --preview "$0 --row-peek {}" \
  --preview-window 'right,60%,noinfo,<70(down,60%,noinfo)' \
  --bind 'tab:down,btab:up' \
  --bind "every(5):bg-transform($0 --tick)" \
  --bind 'ctrl-/:toggle-preview' \
  --bind "ctrl-s:execute($0 --row-send {})" \
  --bind "alt-s:execute($0 --row-send {})" \
  --bind "ctrl-v:execute($0 --row-read {})" \
  --bind "ctrl-r:transform($0 --cycle-host)" \
  --bind "ctrl-t:transform($0 --cycle-agent)" \
  --bind "ctrl-a:execute-silent($0 --filter live)+change-prompt( live  )+reload($0 --rows)" \
  --bind "ctrl-y:execute-silent($0 --filter needs)+change-prompt( needs you  )+reload($0 --rows)" \
  --bind "ctrl-o:execute-silent($0 --filter running)+change-prompt( ● run  )+reload($0 --rows)" \
  --bind "ctrl-x:execute-silent($0 --filter stale)+change-prompt( ✗ stale  )+reload($0 --rows)" \
  --bind "ctrl-d:execute-silent($0 --purge)+reload($0 --rows)" \
)

[ -z "$selected" ] && exit 0

# Route by host tag ([home]/[hub]); sid is the last tab-separated field.
host_tag=$(row_host "$selected")
sid=$(row_sid "$selected")
if [ "$host_tag" = "home" ]; then
  switch_to "$sid"
else
  # Remote hub: nested mosh session, created on demand (flagged @hub).
  if tmux has-session -t "=$host_tag" 2>/dev/null; then
    ssh "$host_tag" "$RA --switch '$sid'" 2>/dev/null || true
  else
    # First time: select the agent's window on the host, then attach that
    # session directly via mosh so we land on it, not the host's home session.
    tsession=$(ssh "$host_tag" "$RA --target '$sid'" 2>/dev/null)
    ssh "$host_tag" "$RA --switch '$sid'" 2>/dev/null || true
    tmux new-session -d -s "$host_tag" \
      "/bin/zsh -lc 'mosh --predict=experimental $host_tag -- tmux attach -t ${tsession:-home}'"
    flag_hub "$host_tag"
  fi
  tmux switch-client -t "=$host_tag"
fi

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
# --list takes a filter: a state, "needs" (your move) or "live" (not stale).

STATUS_DIR="$HOME/.agent/session-monitor"

# Remote hub hosts to span (space-separated ssh aliases), overridable via env.
HUB_HOSTS="${HUB_HOSTS:-archie}"
HOST_STATE="$HOME/.cache/agent-host"
mkdir -p "$HOME/.cache" 2>/dev/null
RA='~/code/seabbs/dotfiles/scripts/agent-sessions.sh'
host_scope() { cat "$HOST_STATE" 2>/dev/null || echo all; }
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
    lmt=$(stat -f %m "$lock" 2>/dev/null || stat -c %Y "$lock" 2>/dev/null || echo 0)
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
  local filter="${1:-}" scope h; scope="$(host_scope)"
  if [ "$scope" = "all" ] || [ "$scope" = "home" ]; then
    list_sessions "$filter" | sed 's/^/[home] /'
  fi
  for h in $(remote_hubs); do
    if [ "$scope" = "all" ] || [ "$scope" = "$h" ]; then
      remote_cached "$h" "agents-${filter:-all}" --list $filter \
        | sed "s/^/[$h] /"
    fi
  done
}

# What a recorded state means now. The record is only as good as the last hook
# that fired: an agent killed mid-turn says "running" for ever, so a pane that
# has gone, or silence for RUN_MAX while running (12h, longer than any one
# tool call should take) or a day otherwise, is stale.
RUN_MAX="${AGENT_RUN_MAX:-43200}"
real_state() {  # state age pane panes
  if [ -n "$3" ] && [ -n "$4" ] \
      && ! printf '%s\n' "$4" | grep -qxF -- "$3"; then
    echo stale
  elif [ "$1" = running ] && [ "$2" -gt "$RUN_MAX" ]; then
    echo stale
  elif [ "$1" != running ] && [ "$2" -gt 86400 ]; then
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
  local panes
  panes=$(tmux list-panes -a -F '#{pane_id}' 2>/dev/null)
  while IFS=$'\t' read -r filepath pane; do
    [ -z "$pane" ] && continue
    if ! printf '%s\n' "$panes" \
        | grep -qxF -- "$pane"; then
      rm -f "$filepath"
    fi
  done < <(
    jq -r '[input_filename, .tmux_pane // ""] | @tsv' "${files[@]}"
  )
}

list_sessions() {
  local filter="${1:-}"
  [ -d "$STATUS_DIR" ] || return 0
  local files
  files=("$STATUS_DIR"/*.json)
  [ -f "${files[0]}" ] || return 0
  local now panes
  now=$(date +%s)
  panes=$(tmux list-panes -a -F '#{pane_id}' 2>/dev/null)

  # Single jq call reads every session file in one fork.
  jq -r '[input_filename, .state, .project, .tmux_session,
          .tmux_window, .updated,
          .tmux_pane // "", .agent // "claude"]
         | map(tostring | gsub("[\\t\\n\u001f]"; " ")) | join("\u001f")' \
    "${files[@]}" |
  while IFS=$'\037' read -r filepath state project ts tw updated pane_id agent; do
    local sid age age_str
    sid=$(basename "$filepath" .json)
    age=$(( now - updated ))

    state=$(real_state "$state" "$age" "$pane_id" "$panes")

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
      gemini) agent_label="G" ;;
      agy)    agent_label="A" ;;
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

status_bar() {
  [ -d "$STATUS_DIR" ] || return 0
  local files
  files=("$STATUS_DIR"/*.json)
  [ -f "${files[0]}" ] || return 0
  local now panes
  now=$(date +%s)
  panes=$(tmux list-panes -a -F '#{pane_id}' 2>/dev/null)
  local total=0 running=0 permission=0 waiting=0 idle=0
  while IFS=$'\t' read -r state updated pane_id; do
    state=$(real_state "$state" $(( now - updated )) "$pane_id" "$panes")
    [ "$state" = stale ] && continue
    total=$(( total + 1 ))
    case "$state" in
      running)    running=$(( running + 1 )) ;;
      permission) permission=$(( permission + 1 )) ;;
      waiting)    waiting=$(( waiting + 1 )) ;;
      idle)       idle=$(( idle + 1 )) ;;
    esac
  done < <(jq -r '[.state, .updated, .tmux_pane // ""] | @tsv' "${files[@]}")
  [ "$total" -eq 0 ] && return 0

  # Build segments
  local parts=""
  if [ "$permission" -gt 0 ]; then
    parts="#[fg=#f7768e,bold]▲${permission}"
  fi
  if [ "$running" -gt 0 ]; then
    [ -n "$parts" ] && parts="$parts "
    parts="${parts}#[fg=#9ece6a]●${running}"
  fi
  if [ "$waiting" -gt 0 ]; then
    [ -n "$parts" ] && parts="$parts "
    parts="${parts}#[fg=#a9b1d6]◐${waiting}"
  fi
  if [ "$idle" -gt 0 ]; then
    [ -n "$parts" ] && parts="$parts "
    parts="${parts}#[fg=#565f89]○${idle}"
  fi
  printf "%s#[default]" "$parts"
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
  panes=$(tmux list-panes -a -F '#{pane_id}' 2>/dev/null)
  while IFS=$'\037' read -r filepath pane state updated; do
    if [ "$(real_state "$state" $(( now - updated )) "$pane" "$panes")" \
        = stale ]; then
      rm -f "$filepath"
      count=$(( count + 1 ))
    fi
  done < <(
    jq -r '[input_filename, .tmux_pane // "",
            .state, .updated]
           | map(tostring) | join("\u001f")' "${files[@]}"
  )
  printf "Purged %d stale session(s)\n" "$count"
}

# Facts about a session, then its screen as it is now.
peek() {
  local f="$STATUS_DIR/$1.json" pane cwd state updated now shown
  [ -f "$f" ] || { echo "This session has ended."; return; }
  IFS=$'\037' read -r pane cwd state updated < <(
    jq -r '[.tmux_pane // "", .cwd, .state, .updated]
           | map(tostring) | join("\u001f")' "$f"
  )
  now=$(date +%s)
  shown=$(real_state "$state" $(( now - updated )) "$pane" \
    "$(tmux list-panes -a -F '#{pane_id}' 2>/dev/null)")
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
  printf '\033[2m────────────────────────────\033[0m\n'
  [ -n "$pane" ] || { echo "Not in tmux, so there is no screen to show."; return; }
  # Blank lines below the last output would push it out of the preview.
  tmux capture-pane -ep -t "$pane" 2>/dev/null \
    | awk '{ l[NR] = $0; t = $0; gsub(/\033\[[0-9;]*m/, "", t)
             if (t ~ /[^ ]/) n = NR
             # Rules drawn for a wider window would wrap over several lines.
             gsub(/(─)(─)(─)(─)(─)+/, "────", l[NR]) }
           END { for (i = 1; i <= n; i++) print l[i] }' \
    | tail -n "${PEEK_LINES:-60}"
}

# Keep a peek up to date until fzf closes it. One ssh for a remote session.
watch_peek() {
  while printf '\033[2J\033[H' && peek "$1"; do sleep 3; done
}

# Type a message into an agent. Refused unless an agent is there to read it:
# the same keys would run as a command in a shell, or answer a permission
# prompt.
send_to() {
  local f="$STATUS_DIR/$1.json" text pane state updated shown cmd
  text=$(printf '%s' "$2" | base64 --decode 2>/dev/null)
  [ -n "$text" ] || { echo "nothing to send"; return 1; }
  [ -f "$f" ] || { echo "that session has ended"; return 1; }
  IFS=$'\037' read -r pane state updated < <(
    jq -r '[.tmux_pane // "", .state, .updated]
           | map(tostring) | join("\u001f")' "$f"
  )
  [ -n "$pane" ] || { echo "that session is not in tmux"; return 1; }
  shown=$(real_state "$state" $(( $(date +%s) - updated )) "$pane" \
    "$(tmux list-panes -a -F '#{pane_id}' 2>/dev/null)")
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

FILTER_STATE="$HOME/.cache/agent-filter"
picker_rows() { list_hosts "$(cat "$FILTER_STATE" 2>/dev/null || echo live)"; }

KEYS1='Enter open  C-s message  C-y needs you  C-o running  C-a live'
KEYS2='C-x stale  C-d purge stale  C-r host  C-/ hide screen'
# The header: how things stand, then the keys.
tally() {
  list_hosts | awk -F'\t' '
    $1 ~ /permission|waiting|idle/ { y++ } $1 ~ /running/ { r++ }
    $1 ~ /stale/ { s++ }
    END { printf "%d need you · %d running · %d stale\n", y, r, s }'
  printf '%s\n%s' "$KEYS1" "$KEYS2"
}

# Sub-commands
case "${1:-}" in
  --list)   list_sessions "${2:-}"; exit 0 ;;
  --peek)   peek "$2"; exit 0 ;;
  --watch-peek) watch_peek "$2"; exit 0 ;;
  --send)   send_to "$2" "$3"; exit $? ;;
  --row-peek) on_host "$(row_host "$2")" --watch-peek "$(row_sid "$2")"
              exit 0 ;;
  --row-send) ask_and_send "$2"; exit 0 ;;
  --rows)   picker_rows; exit 0 ;;
  --filter) echo "$2" > "$FILTER_STATE"; exit 0 ;;
  --tally)  tally; exit 0 ;;
  --list-hosts) list_hosts "$2"; exit 0 ;;
  --cycle-host)
    cur="$(host_scope)"
    order=(all home $(remote_hubs))
    n=all
    for i in "${!order[@]}"; do
      [ "${order[$i]}" = "$cur" ] && \
        n="${order[$(( (i + 1) % ${#order[@]} ))]}" && break
    done
    echo "$n" > "$HOST_STATE"
    printf 'change-prompt(%s ❯ )+reload(%s --rows)' "$n" "$0"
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
echo live > "$FILTER_STATE"

if [ -z "$(list_hosts)" ]; then
  printf "\n  No active agent sessions.\n"
  printf "  Sessions are tracked via CLI agent hooks.\n\n"
  read -r -n 1
  exit 0
fi

# load fires after every reload, so the list renews itself every 5 seconds.
selected=$(picker_rows | fzf \
  --no-sort --track \
  --delimiter=$'\t' \
  --with-nth=1..4 \
  --border-label ' agents ' \
  --prompt ' live  ' \
  --header "$(tally)" \
  --preview "$0 --row-peek {}" \
  --preview-window 'right,60%,wrap,follow,<70(down,60%,wrap,follow)' \
  --bind 'tab:down,btab:up' \
  --bind "load:transform-header($0 --tally)+reload-sync(sleep 5; $0 --rows)" \
  --bind 'ctrl-/:toggle-preview' \
  --bind "ctrl-s:execute($0 --row-send {})" \
  --bind "ctrl-r:transform($0 --cycle-host)" \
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

#!/bin/bash
# agent-sessions.sh — tmux popup: list and switch to AI CLI agent sessions
# Reads state from ~/.agent/session-monitor/
#
# Usage:
#   agent-sessions.sh            interactive fzf picker
#   agent-sessions.sh --list     list sessions (for scripting)
#   agent-sessions.sh --count    count active sessions
#   agent-sessions.sh --status   tmux status bar segment
#   agent-sessions.sh --clean    remove stale entries
#   agent-sessions.sh --switch ID  switch to session by ID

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
  local host="$1" key="$2" cmd="$3"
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
        "$host" "$cmd" >"$cache.tmp" 2>/dev/null && mv "$cache.tmp" "$cache"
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
  local filter="${1:-}" tool="${2:-$(agent_scope)}" scope h
  scope="$(host_scope)"
  local badge=""
  case "$tool" in
    claude) badge='\[C\]' ;;
    agy)    badge='\[A\]' ;;
    pi)     badge='\[P\]' ;;
  esac
  {
    if [ "$scope" = "all" ] || [ "$scope" = "home" ]; then
      list_sessions "$filter" "$tool" | sed 's/^/[home] /'
    fi
    for h in $(remote_hubs); do
      if [ "$scope" = "all" ] || [ "$scope" = "$h" ]; then
        remote_cached "$h" "agents-${filter:-all}" "$RA --list $filter" \
          | sed "s/^/[$h] /"
      fi
    done
  } | if [ -n "$badge" ]; then grep -E "$badge" || true; else cat; fi
}

# Return 0 when a pane is missing, recycled into another session, or exited back
# to an idle shell.
pane_is_dead_or_shell() {
  local pane_id="$1" panes="$2" age="${3:-999}" want_ts="${4:-}" line sess cmd rest
  [ -z "$pane_id" ] || [ -z "$panes" ] && return 1
  line=$(printf '%s\n' "$panes" | awk -F'|' -v p="$pane_id" '$1==p {print; exit}')
  [ -z "$line" ] && return 0
  rest="${line#*|}"
  sess="${rest%%|*}"
  cmd="${rest#*|}"
  [ -n "$want_ts" ] && [ -n "$sess" ] && [ "$sess" != "$want_ts" ] && return 0
  case "$cmd" in
    zsh|-zsh|bash|-bash|fish|-fish)
      [ "$age" -gt 60 ] && return 0
      ;;
  esac
  return 1
}

clean_stale() {
  [ -d "$STATUS_DIR" ] || return 0
  local files
  files=("$STATUS_DIR"/*.json)
  [ -f "${files[0]}" ] || return 0
  local panes now
  now=$(date +%s)
  panes=$(tmux list-panes -a -F '#{pane_id}|#{session_name}|#{pane_current_command}' 2>/dev/null)
  [ -z "$panes" ] && return 0
  while IFS=$'\x1f' read -r filepath pane ts updated; do
    [ -z "$pane" ] && continue
    local age=$(( now - ${updated:-0} ))
    if pane_is_dead_or_shell "$pane" "$panes" "$age" "$ts"; then
      rm -f "$filepath"
    fi
  done < <(
    jq -r '[input_filename, (.tmux_pane // ""), (.tmux_session // ""),
            (.updated | tostring)] | join("\u001f")' "${files[@]}"
  )
}

list_sessions() {
  local filter="${1:-}" tool_filter="${2:-all}"
  [ -d "$STATUS_DIR" ] || return 0
  local files
  files=("$STATUS_DIR"/*.json)
  [ -f "${files[0]}" ] || return 0
  local now panes
  now=$(date +%s)
  panes=$(tmux list-panes -a -F '#{pane_id}|#{session_name}|#{pane_current_command}' 2>/dev/null)

  # Single jq call reads every session file in one fork. Use unit separator
  # (\u001f) rather than @tsv: bash collapses consecutive whitespace IFS
  # delimiters (including \t) when tmux_session or tmux_window is empty.
  jq -r '[input_filename, .state, .project, (.tmux_session // ""),
          (.tmux_window // ""), (.updated | tostring),
          (.tmux_pane // ""), (.agent // "claude")] | join("\u001f")' \
    "${files[@]}" |
  while IFS=$'\x1f' read -r filepath state project ts tw updated pane_id agent; do
    if [ -n "$tool_filter" ] && [ "$tool_filter" != "all" ] &&
      [ "$agent" != "$tool_filter" ]; then
      continue
    fi
    local sid age age_str
    sid=$(basename "$filepath" .json)
    age=$(( now - updated ))

    # Stale detection: pane gone/recycled, exited to bare shell, standalone
    # agy entry (background subagent without tmux), standalone running >4h, or
    # idle/waiting >24h.
    if pane_is_dead_or_shell "$pane_id" "$panes" "$age" "$ts"; then
      state="stale"
    elif [ "$agent" = "agy" ] && [ -z "$pane_id" ] && [ -n "$panes" ]; then
      state="stale"
    elif [ -z "$pane_id" ] && [ "$state" = "running" ] && [ "$age" -gt 14400 ]; then
      state="stale"
    elif [ "$age" -gt 86400 ] && [ "$state" != "running" ]; then
      state="stale"
    fi

    # Apply filter
    if [ -n "$filter" ] && [ "$filter" != "$state" ]; then
      continue
    fi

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
    else
      age_str="$(( age / 3600 ))h"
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

    # Sort: permission > running > waiting > idle > stale
    # Within same state, sort by recency (most recent first)
    local sort_key
    case "$state" in
      permission) sort_key=1 ;;
      running)    sort_key=2 ;;
      waiting)    sort_key=3 ;;
      idle)       sort_key=4 ;;
      stale)      sort_key=5 ;;
      *)          sort_key=9 ;;
    esac

    # Pad updated to fixed width for secondary sort (descending)
    local inv_updated=$(( 9999999999 - updated ))

    printf "%d\t%010d\t%s [%s] %-10s\t%-20s\t%-15s\t%s\t%s\n" \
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

_fmt_agent_status() {
  local tag="$1" colour="$2" perm="$3" run="$4" wait="$5" idle="$6"
  local tot=$(( perm + run + wait + idle ))
  [ "$tot" -eq 0 ] && return 0
  local seg="#[fg=${colour},bold]${tag}#[default]"
  [ "$perm" -gt 0 ] && seg="${seg} #[fg=#f7768e,bold]▲${perm}"
  [ "$run" -gt 0 ]  && seg="${seg} #[fg=#9ece6a]●${run}"
  [ "$wait" -gt 0 ] && seg="${seg} #[fg=#a9b1d6]◐${wait}"
  [ "$idle" -gt 0 ] && seg="${seg} #[fg=#565f89]○${idle}"
  printf '%s#[default]' "$seg"
}

status_bar() {
  [ -d "$STATUS_DIR" ] || return 0
  local files
  files=("$STATUS_DIR"/*.json)
  [ -f "${files[0]}" ] || return 0
  local now panes
  now=$(date +%s)
  panes=$(tmux list-panes -a -F '#{pane_id}|#{session_name}|#{pane_current_command}' 2>/dev/null)

  local c_perm=0 c_run=0 c_wait=0 c_idle=0
  local a_perm=0 a_run=0 a_wait=0 a_idle=0
  local p_perm=0 p_run=0 p_wait=0 p_idle=0

  while IFS=$'\x1f' read -r state updated pane_id ts agent; do
    local age=$(( now - updated ))
    if pane_is_dead_or_shell "$pane_id" "$panes" "$age" "$ts"; then
      continue
    fi
    [ "$agent" = "agy" ] && [ -z "$pane_id" ] && [ -n "$panes" ] && continue
    [ -z "$pane_id" ] && [ "$state" = "running" ] && [ "$age" -gt 14400 ] && continue
    [ "$age" -gt 86400 ] && [ "$state" != "running" ] && continue

    case "${agent}:${state}" in
      agy:permission) a_perm=$(( a_perm + 1 )) ;;
      agy:running)    a_run=$(( a_run + 1 )) ;;
      agy:waiting)    a_wait=$(( a_wait + 1 )) ;;
      agy:idle)       a_idle=$(( a_idle + 1 )) ;;
      pi:permission)  p_perm=$(( p_perm + 1 )) ;;
      pi:running)     p_run=$(( p_run + 1 )) ;;
      pi:waiting)     p_wait=$(( p_wait + 1 )) ;;
      pi:idle)        p_idle=$(( p_idle + 1 )) ;;
      *:permission)   c_perm=$(( c_perm + 1 )) ;;
      *:running)      c_run=$(( c_run + 1 )) ;;
      *:waiting)      c_wait=$(( c_wait + 1 )) ;;
      *:idle)         c_idle=$(( c_idle + 1 )) ;;
    esac
  done < <(
    jq -r '[.state, (.updated | tostring), (.tmux_pane // ""),
            (.tmux_session // ""), (.agent // "claude")] | join("\u001f")' \
      "${files[@]}"
  )

  local out="" seg
  for seg in \
    "$(_fmt_agent_status C '#7dcfff' "$c_perm" "$c_run" "$c_wait" "$c_idle")" \
    "$(_fmt_agent_status A '#bb9af7' "$a_perm" "$a_run" "$a_wait" "$a_idle")" \
    "$(_fmt_agent_status P '#e0af68' "$p_perm" "$p_run" "$p_wait" "$p_idle")"; do
    [ -z "$seg" ] && continue
    [ -n "$out" ] && out="$out "
    out="${out}${seg}"
  done
  [ -n "$out" ] && printf '%s' "$out"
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
  panes=$(tmux list-panes -a -F '#{pane_id}|#{session_name}|#{pane_current_command}' 2>/dev/null)
  while IFS=$'\x1f' read -r filepath pane ts agent state updated; do
    local age=$(( now - updated )) remove=false
    if pane_is_dead_or_shell "$pane" "$panes" "$age" "$ts"; then
      remove=true
    elif [ "$agent" = "agy" ] && [ -z "$pane" ]; then
      remove=true
    elif [ -z "$pane" ] && [ "$state" = "running" ] && [ "$age" -gt 14400 ]; then
      remove=true
    elif [ "$age" -gt 86400 ] && [ "$state" != "running" ]; then
      remove=true
    fi
    if [ "$remove" = true ]; then
      rm -f "$filepath"
      count=$(( count + 1 ))
    fi
  done < <(
    jq -r '[input_filename, (.tmux_pane // ""), (.tmux_session // ""),
            (.agent // "claude"), .state, (.updated | tostring)] | join("\u001f")' \
      "${files[@]}"
  )
  printf "Purged %d stale session(s)\n" "$count"
}

# Sub-commands
case "${1:-}" in
  --list)   list_sessions "${2:-}" "${3:-all}"; exit 0 ;;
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
    printf 'change-prompt(%s/%s ❯ )+reload(%s --list-hosts)' \
      "$n" "$(agent_scope)" "$0"
    exit 0
    ;;
  --cycle-agent)
    cur="$(agent_scope)"
    order=(all claude agy)
    n=all
    for i in "${!order[@]}"; do
      [ "${order[$i]}" = "$cur" ] && \
        n="${order[$(( (i + 1) % ${#order[@]} ))]}" && break
    done
    echo "$n" > "$AGENT_STATE"
    printf 'change-prompt(%s/%s ❯ )+reload(%s --list-hosts)' \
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
      ssh "$_h" "$RA --purge" 2>/dev/null
      rm -f "$CACHE_DIR/$_h"-agents-* 2>/dev/null
      ssh "$_h" "$RA --list" >"$CACHE_DIR/$_h-agents-all" 2>/dev/null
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
sessions=$(list_hosts)

if [ -z "$sessions" ]; then
  printf "\n  No active agent sessions.\n"
  printf "  Sessions are tracked via CLI agent hooks.\n\n"
  read -r -n 1
  exit 0
fi

selected=$(printf '%s\n' "$sessions" | fzf \
  --no-sort \
  --delimiter=$'\t' \
  --with-nth=1..4 \
  --border-label ' agent sessions ' \
  --prompt ' all/all ❯ ' \
  --header $'C-r host  C-t agent  C-a all  C-p ▲perm  C-o ●run  C-w ◐wait  C-i ○idle  C-x ✗stale  C-d purge' \
  --bind 'tab:down,btab:up' \
  --bind "ctrl-r:transform($0 --cycle-host)" \
  --bind "ctrl-t:transform($0 --cycle-agent)" \
  --bind "ctrl-a:change-prompt( all  )+reload($0 --list-hosts)" \
  --bind "ctrl-p:change-prompt( ▲ perm  )+reload($0 --list-hosts permission)" \
  --bind "ctrl-o:change-prompt( ● run  )+reload($0 --list-hosts running)" \
  --bind "ctrl-w:change-prompt( ◐ wait  )+reload($0 --list-hosts waiting)" \
  --bind "ctrl-i:change-prompt( ○ idle  )+reload($0 --list-hosts idle)" \
  --bind "ctrl-x:change-prompt( ✗ stale  )+reload($0 --list-hosts stale)" \
  --bind "ctrl-d:execute-silent($0 --purge)+reload($0 --list-hosts)" \
)

[ -z "$selected" ] && exit 0

# Route by host tag ([home]/[hub]); sid is the last tab-separated field.
host_tag=$(printf '%s' "$selected" | sed -E 's/^\[([^]]+)\].*/\1/')
sid=$(printf '%s' "$selected" | awk -F'\t' '{print $NF}')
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

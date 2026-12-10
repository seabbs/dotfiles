#!/bin/bash
# agent-session-track.sh — AI CLI agent hook for session monitoring
# Writes per-session state to ~/.agent/session-monitor/<id>.json
#
# Supports:
#   Claude Code (JSON on stdin)
#   Antigravity / agy (JSON on stdin + args: agy [event])

STATUS_DIR="$HOME/.agent/session-monitor"
mkdir -p "$STATUS_DIR"

INPUT=$(cat)

# Extract basic info
AGENT="${1:-claude}"
EVENT="${2:-}"
SESSION_ID=""

emit_ok() {
  [ "$AGENT" = "agy" ] && printf '{}\n'
  exit 0
}

if [ "$AGENT" = "claude" ]; then
  SESSION_ID=$(printf '%s' "$INPUT" | jq -r '.session_id // empty')
  [ -z "$EVENT" ] && EVENT=$(printf '%s' "$INPUT" | jq -r '.hook_event_name // empty')
elif [ "$AGENT" = "agy" ]; then
  PARENT_ID=$(printf '%s' "$INPUT" |
    jq -r '.parentConversationId // empty')
  [ -n "$PARENT_ID" ] && emit_ok
  [ -z "$EVENT" ] && EVENT=$(printf '%s' "$INPUT" |
    jq -r '.hookEventName // empty')
  if [ "$EVENT" = "PreInvocation" ]; then
    INV_NUM=$(printf '%s' "$INPUT" | jq -r '.invocationNum // 0')
    [ "${INV_NUM:-0}" != "0" ] && emit_ok
  fi
  # Key by tmux pane inside tmux: agy's background language server runs
  # subagent hooks without TMUX_PANE (cannot be switched to in tmux), while
  # interactive TUI sessions carry TMUX_PANE.
  if [ -n "${TMUX_PANE:-}" ]; then
    SESSION_ID="agy-pane-${TMUX_PANE#%}"
  elif [ -n "${AGENT_TRACK_ALLOW_NO_TMUX:-}" ]; then
    SESSION_ID=$(printf '%s' "$INPUT" |
      jq -r '.conversationId // .session_id // empty')
    [ -z "$SESSION_ID" ] && SESSION_ID="agy-standalone"
  else
    emit_ok
  fi
else
  SESSION_ID=$(printf '%s' "$INPUT" | jq -r '.session_id // empty')
  if [ -z "$SESSION_ID" ]; then
    if [ -n "${TMUX_PANE:-}" ]; then
      SESSION_ID="${AGENT}-${TMUX_PANE#%}"
    else
      SESSION_ID="${AGENT}-standalone"
    fi
  fi
fi

[ -z "$SESSION_ID" ] && emit_ok
STATUS_FILE="$STATUS_DIR/$SESSION_ID.json"

# Replace any earlier agy conversation file on the same tmux pane
if [ "$AGENT" = "agy" ] && [ "$EVENT" = "SessionStart" ] &&
  [ -n "${TMUX_PANE:-}" ]; then
  for prev in "$STATUS_DIR"/*.json; do
    [ -f "$prev" ] && [ "$prev" != "$STATUS_FILE" ] || continue
    if [ "$(jq -r '(.agent // "") + ":" + (.tmux_pane // "")' "$prev" \
      2>/dev/null)" = "agy:$TMUX_PANE" ]; then
      rm -f "$prev"
    fi
  done
fi

# SessionEnd: clean up
if [ "$EVENT" = "SessionEnd" ]; then
  rm -f "$STATUS_FILE"
  emit_ok
fi

# Map event to state
case "$EVENT" in
  # Claude and Antigravity active events
  SessionStart|UserPromptSubmit|PreInvocation|PreToolUse|PostToolUse)
    STATE="running"
    ;;
  Stop)
    STATE="waiting"
    ;;
  Notification)
    MATCHER=$(printf '%s' "$INPUT" | jq -r '.notification_type // empty')
    case "$MATCHER" in
      permission_prompt) STATE="permission" ;;
      idle_prompt)       STATE="idle" ;;
      *)                 STATE="waiting" ;;
    esac
    ;;
  *)
    # Default to running for start events, waiting for others
    if [[ "$EVENT" == *"Start"* ]]; then
      STATE="running"
    else
      STATE="waiting"
    fi
    ;;
esac

CWD=$(printf '%s' "$INPUT" | jq -r '.cwd // .workspacePaths[0] // empty')
[ -z "$CWD" ] && CWD="$PWD"
PROJECT=$(basename "$CWD")

# Tmux context
PANE_ID="${TMUX_PANE:-}"
TMUX_SESSION="" TMUX_WINDOW="" TMUX_WINNAME=""
if [ -n "$PANE_ID" ]; then
  TMUX_INFO=$(tmux display-message -t "$PANE_ID" \
    -p '#{session_name}|#{window_index}|#{window_name}' \
    2>/dev/null || true)
  if [ -n "$TMUX_INFO" ]; then
    TMUX_SESSION="${TMUX_INFO%%|*}"
    rest="${TMUX_INFO#*|}"
    TMUX_WINDOW="${rest%%|*}"
    TMUX_WINNAME="${rest#*|}"
  fi
fi

TMP_FILE=$(mktemp "$STATUS_DIR/.tmp.XXXXXX")
jq -n \
  --arg state "$STATE" \
  --arg cwd "$CWD" \
  --arg project "$PROJECT" \
  --arg pane "$PANE_ID" \
  --arg ts "$TMUX_SESSION" \
  --arg tw "$TMUX_WINDOW" \
  --arg twn "$TMUX_WINNAME" \
  --arg agent "$AGENT" \
  --argjson updated "$(date +%s)" \
  '{state:$state,cwd:$cwd,project:$project,
    tmux_pane:$pane,tmux_session:$ts,
    tmux_window:$tw,tmux_window_name:$twn,
    agent:$agent,
    updated:$updated}' \
  > "$TMP_FILE" \
  && mv "$TMP_FILE" "$STATUS_FILE"

# Deliver inbox messages when session is waiting for input (Claude only for now)
if [ "$AGENT" = "claude" ] && { [ "$STATE" = "waiting" ] || [ "$STATE" = "idle" ]; }; then
  INBOX_FILE="$HOME/.claude/inbox/$SESSION_ID.md"
  if [ -f "$INBOX_FILE" ]; then
    DELIVER="$HOME/code/seabbs/dotfiles/scripts/claude-inbox-deliver.sh"
    [ -x "$DELIVER" ] && "$DELIVER" "$SESSION_ID" &
  fi
fi

emit_ok

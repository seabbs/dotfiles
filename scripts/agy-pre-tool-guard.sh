#!/usr/bin/env bash
# agy-pre-tool-guard.sh — Antigravity PreToolUse hook adapter.
# Bridges agy's camelCase PreToolUse payloads to the shared Claude hooks
# (compute-guard.sh, pr-body-guard.sh) and enforces pre-pr-checks before
# gh pr create. Fails open everywhere and always emits strict PreToolUse JSON.
set -u

allow() {
  printf '{"decision":"allow"}\n'
  exit 0
}

deny() {
  jq -cn --arg r "$1" '{decision:"deny",reason:$r}'
  exit 0
}

command -v jq >/dev/null 2>&1 || allow
event="$(cat)"
[ -n "$event" ] || allow

tool="$(printf '%s' "$event" | jq -r '.toolCall.name // empty' 2>/dev/null)"
cwd="$(printf '%s' "$event" | jq -r '.cwd // empty' 2>/dev/null)"
cmd="$(printf '%s' "$event" |
  jq -r '.toolCall.args.CommandLine // empty' 2>/dev/null)"

claude_tool=""
case "$tool" in
  run_command) claude_tool="Bash" ;;
  invoke_subagent|run_workflow) claude_tool="Agent" ;;
  *) allow ;;
esac

hooks_dir="${CLAUDE_HOOKS_DIR:-$HOME/.claude/hooks}"
if [ ! -d "$hooks_dir" ]; then
  here="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
  [ -d "$here/../claude/hooks" ] && hooks_dir="$here/../claude/hooks"
fi

claude_ev="$(jq -cn \
  --arg t "$claude_tool" \
  --arg c "$cmd" \
  --arg d "$cwd" \
  '{tool_name:$t,cwd:$d,tool_input:{command:$c}}')"

run_claude_hook() {
  local script="$1" out dec reason
  [ -x "$script" ] || return 0
  out="$(printf '%s' "$claude_ev" | bash "$script" 2>/dev/null)" || return 0
  [ -n "$out" ] || return 0
  dec="$(printf '%s' "$out" |
    jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null)"
  if [ "$dec" = "deny" ]; then
    reason="$(printf '%s' "$out" |
      jq -r '.hookSpecificOutput.permissionDecisionReason // "Blocked by hook"' \
        2>/dev/null)"
    deny "$reason"
  fi
}

run_claude_hook "$hooks_dir/compute-guard.sh"

if [ "$claude_tool" = "Bash" ] && [ -n "$cmd" ]; then
  run_claude_hook "$hooks_dir/pr-body-guard.sh"

  nl=$'\n'
  pr_re="(^|[;&|(${nl}])[[:space:]]*gh[[:space:]]+pr[[:space:]]+create([[:space:]]|$)"
  if [[ "$cmd" =~ $pr_re ]] && [[ "$cmd" != *"# checks-passed"* ]]; then
    deny "Pre-PR checks required. Spawn a subagent via invoke_subagent running the pre-pr-checks skill. When it reports ready, retry this command with a trailing # checks-passed comment."
  fi
fi

allow

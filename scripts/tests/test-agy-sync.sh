#!/bin/bash
# shellcheck disable=SC2015  # pass and bad never fail
# Tests Antigravity (agy) sync configs, hooks, session tracking, and aliases.
# Usage: test-agy-sync.sh [path-to-dotfiles-root]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${1:-$(cd "$HERE/../.." && pwd)}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/agy-sync.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

fail=0
pass() { echo "PASS: $1"; }
bad() { echo "FAIL: $1"; fail=1; }

# --------------------------------------------------------------- 1. configs

HOOKS="$ROOT/.gemini/config/hooks.json"
if [ -f "$HOOKS" ] && jq empty "$HOOKS" 2>/dev/null; then
  pass "hooks.json is valid JSON"
else
  bad "hooks.json missing or invalid JSON"
fi

if [ -f "$HOOKS" ] &&
  jq -e '
    (.["session-tracker"].SessionStart | type == "array") and
    (.["session-tracker"].SessionStart[0].command != null) and
    (.["session-tracker"].PreInvocation[0].command != null) and
    (.["session-tracker"].Stop[0].command != null) and
    (.["session-tracker"].PreToolUse[0].hooks[0].command != null) and
    (.["session-tracker"].PostToolUse[0].hooks[0].command != null) and
    (.["pre-tool-guards"].PreToolUse[0].hooks[0].command != null)
  ' "$HOOKS" >/dev/null 2>&1; then
  pass "hooks.json matches Antigravity flat/grouped event schema"
else
  bad "hooks.json schema mismatch"
fi

SKILLS_JSON="$ROOT/.gemini/config/skills.json"
if [ -f "$SKILLS_JSON" ] &&
  jq -e '
    (.entries | map(.path) | index("~/code/seabbs/skills/plugins/dev-workflow/skills")) != null and
    (.entries | map(.path) | index("~/code/seabbs/skills/plugins/bot-automation/skills")) != null and
    (.entries | map(.path) | index("~/.claude/skills")) != null
  ' "$SKILLS_JSON" >/dev/null 2>&1; then
  pass "skills.json declares seabbs/skills plugins and ~/.claude/skills"
else
  bad "skills.json missing or incomplete"
fi

cmds=(
  academic-revise check-requirements mark-pr-agent
  performance-review read-up refactor
  stats-implement stats-review worktree
)
missing_skills=0
for c in "${cmds[@]}"; do
  sf="$ROOT/.gemini/config/skills/$c/SKILL.md"
  if [ ! -f "$sf" ] || ! grep -q "^name: $c$" "$sf" ||
    ! grep -q "^description:" "$sf"; then
    missing_skills=$((missing_skills + 1))
  fi
done
[ "$missing_skills" -eq 0 ] &&
  pass "all 9 custom commands wrapped as SKILL.md" ||
  bad "$missing_skills wrapped command skills missing or lacking frontmatter"

MCP_JSON="$ROOT/.gemini/config/mcp_config.json"
if [ -f "$MCP_JSON" ] &&
  jq -e '.mcpServers.qmd != null and .mcpServers["julia-repl"] != null' \
    "$MCP_JSON" >/dev/null 2>&1; then
  pass "mcp_config.json defines qmd and julia-repl"
else
  bad "mcp_config.json missing qmd or julia-repl"
fi

GEMINI_MD="$ROOT/.gemini/GEMINI.md"
if [ -f "$GEMINI_MD" ] &&
  grep -q "## jj (Jujutsu) + tuicr" "$GEMINI_MD" &&
  grep -q "## Review bot (seabbs-review-bot)" "$GEMINI_MD" &&
  grep -q "## Compute awareness" "$GEMINI_MD" &&
  grep -q "open-in-nvim" "$GEMINI_MD" &&
  grep -q "pr-description" "$GEMINI_MD" &&
  ! grep -q "activate_skill" "$GEMINI_MD"; then
  pass "GEMINI.md synced with latest CLAUDE.md conventions"
else
  bad "GEMINI.md out of date"
fi

# ------------------------------------------------------- 2. session tracker

FAKE_HOME="$WORK/home"
mkdir -p "$FAKE_HOME" "$WORK/myproj"
TRACK="$ROOT/scripts/agent-session-track.sh"
SESSIONS="$ROOT/scripts/agent-sessions.sh"

out="$(printf '%s' \
  '{"conversationId":"conv-42","cwd":"'"$WORK/myproj"'","hookEventName":"SessionStart"}' |
  HOME="$FAKE_HOME" TMUX_PANE="" bash "$TRACK" agy SessionStart 2>&1)"
sf="$FAKE_HOME/.agent/session-monitor/conv-42.json"
if [ "$out" = "{}" ] && [ -f "$sf" ] &&
  [ "$(jq -r '.state + ":" + .agent' "$sf")" = "running:agy" ]; then
  pass "agent-session-track records running agy session and emits {}"
else
  bad "agent-session-track SessionStart: out='$out' file=$(cat "$sf" 2>/dev/null)"
fi

out_inv="$(printf '%s' \
  '{"conversationId":"conv-42","invocationNum":2,"hookEventName":"PreInvocation"}' |
  HOME="$FAKE_HOME" TMUX_PANE="" bash "$TRACK" agy PreInvocation 2>&1)"
[ "$out_inv" = "{}" ] &&
  pass "agent-session-track fast-paths follow-up PreInvocation with {}" ||
  bad "PreInvocation stdout: '$out_inv'"

out_stop="$(printf '%s' \
  '{"conversationId":"conv-42","cwd":"'"$WORK/myproj"'","hookEventName":"Stop"}' |
  HOME="$FAKE_HOME" TMUX_PANE="" bash "$TRACK" agy Stop 2>&1)"
if [ "$out_stop" = "{}" ] &&
  [ "$(jq -r '.state' "$sf" 2>/dev/null)" = "waiting" ]; then
  pass "agent-session-track marks Stop as waiting and emits {}"
else
  bad "agent-session-track Stop: out='$out_stop'"
fi

list_out="$(HOME="$FAKE_HOME" HUB_HOSTS="" bash "$SESSIONS" --list 2>&1)"
printf '%s' "$list_out" | grep -q '\[A\]' &&
  pass "agent-sessions labels agy sessions as [A]" ||
  bad "agent-sessions label: '$list_out'"

# -------------------------------------------------------- 3. pre-tool guard

GUARD="$ROOT/scripts/agy-pre-tool-guard.sh"
HOOK_STUBS="$WORK/claude-hooks"
mkdir -p "$HOOK_STUBS"

cat > "$HOOK_STUBS/compute-guard.sh" <<'EOF'
#!/bin/bash
ev="$(cat)"
tool="$(printf '%s' "$ev" | jq -r '.tool_name // empty')"
if [ "${FAKE_RED:-0}" = "1" ] && [ "$tool" = "Agent" ]; then
  jq -cn '{hookSpecificOutput:{permissionDecision:"deny",permissionDecisionReason:"red load"}}'
fi
EOF

cat > "$HOOK_STUBS/pr-body-guard.sh" <<'EOF'
#!/bin/bash
ev="$(cat)"
cmd="$(printf '%s' "$ev" | jq -r '.tool_input.command // empty')"
case "$cmd" in
  *"gh pr create"*"bad.md"*)
    jq -cn '{hookSpecificOutput:{permissionDecision:"deny",permissionDecisionReason:"missing details block"}}'
    ;;
esac
EOF
chmod +x "$HOOK_STUBS/compute-guard.sh" "$HOOK_STUBS/pr-body-guard.sh"

run_guard() {
  CLAUDE_HOOKS_DIR="$HOOK_STUBS" bash "$GUARD" 2>/dev/null
}

if [ -x "$GUARD" ]; then
  res="$(printf '%s' \
    '{"toolCall":{"name":"run_command","args":{"CommandLine":"ls -la"}},"cwd":"/tmp"}' |
    run_guard)"
  [ "$(printf '%s' "$res" | jq -r '.decision' 2>/dev/null)" = "allow" ] &&
    pass "guard allows normal commands" ||
    bad "guard normal command: '$res'"

  res="$(printf '%s' \
    '{"toolCall":{"name":"invoke_subagent","args":{"Role":"helper"}},"cwd":"/tmp"}' |
    FAKE_RED=1 run_guard)"
  [ "$(printf '%s' "$res" | jq -r '.decision' 2>/dev/null)" = "deny" ] &&
    printf '%s' "$res" | grep -q "red load" &&
    pass "guard bridges invoke_subagent to compute-guard" ||
    bad "guard compute-guard bridge: '$res'"

  res="$(printf '%s' \
    '{"toolCall":{"name":"run_command","args":{"CommandLine":"gh pr create -t x -F bad.md # checks-passed"}},"cwd":"/tmp"}' |
    run_guard)"
  [ "$(printf '%s' "$res" | jq -r '.decision' 2>/dev/null)" = "deny" ] &&
    printf '%s' "$res" | grep -q "missing details block" &&
    pass "guard bridges run_command to pr-body-guard" ||
    bad "guard pr-body-guard bridge: '$res'"

  res="$(printf '%s' \
    '{"toolCall":{"name":"run_command","args":{"CommandLine":"gh pr create -t x -F good.md"}},"cwd":"/tmp"}' |
    run_guard)"
  [ "$(printf '%s' "$res" | jq -r '.decision' 2>/dev/null)" = "deny" ] &&
    printf '%s' "$res" | grep -q "pre-pr-checks" &&
    pass "guard blocks gh pr create without # checks-passed" ||
    bad "guard pre-pr-checks gate: '$res'"

  res="$(printf '%s' \
    '{"toolCall":{"name":"run_command","args":{"CommandLine":"gh pr create -t x -F good.md # checks-passed"}},"cwd":"/tmp"}' |
    run_guard)"
  [ "$(printf '%s' "$res" | jq -r '.decision' 2>/dev/null)" = "allow" ] &&
    pass "guard allows gh pr create after checks-passed and good body" ||
    bad "guard checks-passed allow: '$res'"
else
  bad "scripts/agy-pre-tool-guard.sh missing or not executable"
fi

# --------------------------------------------------- 4. links & zsh aliases

LINK_SH="$ROOT/scripts/link.sh"
if grep -q '\.gemini/config/hooks\.json' "$LINK_SH" &&
  grep -q '\.gemini/config/skills\.json' "$LINK_SH" &&
  grep -q '\.gemini/config/mcp_config\.json' "$LINK_SH" &&
  grep -q '\.gemini/config/skills' "$LINK_SH" &&
  ! grep -q '\.gemini/commands' "$LINK_SH"; then
  pass "link.sh wires ~/.gemini/config files without dangling .gemini/commands"
else
  bad "link.sh missing Antigravity config links"
fi

ALIASES="$ROOT/shell/ai-cli-aliases.zsh"
if zsh -n "$ALIASES" 2>/dev/null &&
  zsh -c "source '$ALIASES'; alias aai >/dev/null && typeset -f aproj aagent aagent-feat >/dev/null" 2>/dev/null; then
  pass "ai-cli-aliases.zsh defines valid aai, aproj, aagent, and aagent-feat"
else
  bad "ai-cli-aliases.zsh missing agy helpers or failed zsh syntax check"
fi

echo
[ "$fail" = 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit "$fail"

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

[ ! -d "$ROOT/.gemini" ] &&
  pass "legacy .gemini/ directory removed from dotfiles repo" ||
  bad ".gemini/ directory still exists in dotfiles repo"

HOOKS="$ROOT/antigravity/config/hooks.json"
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
    (.["session-tracker"].PreToolUse == null) and
    (.["session-tracker"].PostToolUse[0].hooks[0].command != null) and
    (.["pre-tool-guards"].PreToolUse[0].hooks[0].command != null)
  ' "$HOOKS" >/dev/null 2>&1; then
  pass "hooks.json matches Antigravity flat/grouped event schema"
else
  bad "hooks.json schema mismatch"
fi

SKILLS_JSON="$ROOT/antigravity/config/skills.json"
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
  sf="$ROOT/antigravity/config/skills/$c/SKILL.md"
  if [ ! -f "$sf" ] || ! grep -q "^name: $c$" "$sf" ||
    ! grep -q "^description:" "$sf"; then
    missing_skills=$((missing_skills + 1))
  fi
done
[ "$missing_skills" -eq 0 ] &&
  pass "all 9 custom commands wrapped as SKILL.md" ||
  bad "$missing_skills wrapped command skills missing or lacking frontmatter"

MCP_JSON="$ROOT/antigravity/config/mcp_config.json"
if [ -f "$MCP_JSON" ] &&
  jq -e '.mcpServers.qmd != null and .mcpServers["julia-repl"] != null' \
    "$MCP_JSON" >/dev/null 2>&1; then
  pass "mcp_config.json defines qmd and julia-repl"
else
  bad "mcp_config.json missing qmd or julia-repl"
fi

[ ! -f "$ROOT/antigravity/settings.json" ] &&
  pass "obsolete Gemini CLI settings.json not present" ||
  bad "antigravity/settings.json exists"

GEMINI_MD="$ROOT/antigravity/GEMINI.md"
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
  '{"conversationId":"conv-42","workspacePaths":["'"$WORK/myproj"'"],"hookEventName":"SessionStart"}' |
  HOME="$FAKE_HOME" TMUX_PANE="%7" bash "$TRACK" agy SessionStart 2>&1)"
sf="$FAKE_HOME/.agent/session-monitor/agy-pane-7.json"
if [ "$out" = "{}" ] && [ -f "$sf" ] &&
  [ "$(jq -r '.state + ":" + .agent + ":" + .project' "$sf")" = "running:agy:myproj" ]; then
  pass "agent-session-track keys agy by tmux pane, falls back to workspacePaths, and emits {}"
else
  bad "agent-session-track SessionStart: out='$out' file=$(cat "$sf" 2>/dev/null)"
fi

out_sub="$(printf '%s' \
  '{"conversationId":"sub-99","cwd":"'"$WORK/myproj"'","hookEventName":"SessionStart"}' |
  HOME="$FAKE_HOME" TMUX_PANE="%7" bash "$TRACK" agy SessionStart 2>&1)"
agy_count="$(find "$FAKE_HOME/.agent/session-monitor" -name '*.json' | wc -l | tr -d ' ')"
if [ "$out_sub" = "{}" ] && [ "$agy_count" = "1" ] && [ -f "$sf" ]; then
  pass "agent-session-track keeps a single pane-keyed file across subagents without parentConversationId"
else
  bad "subagent created duplicate status files: count=$agy_count out='$out_sub'"
fi

out_inv="$(printf '%s' \
  '{"conversationId":"conv-43","invocationNum":2,"hookEventName":"PreInvocation"}' |
  HOME="$FAKE_HOME" TMUX_PANE="%7" bash "$TRACK" agy PreInvocation 2>&1)"
[ "$out_inv" = "{}" ] &&
  pass "agent-session-track fast-paths follow-up PreInvocation with {}" ||
  bad "PreInvocation stdout: '$out_inv'"

out_stop="$(printf '%s' \
  '{"conversationId":"conv-43","cwd":"'"$WORK/myproj"'","hookEventName":"Stop"}' |
  HOME="$FAKE_HOME" TMUX_PANE="%7" bash "$TRACK" agy Stop 2>&1)"
if [ "$out_stop" = "{}" ] &&
  [ "$(jq -r '.state' "$sf" 2>/dev/null)" = "waiting" ]; then
  pass "agent-session-track marks Stop as waiting and emits {}"
else
  bad "agent-session-track Stop: out='$out_stop'"
fi

# Add a running Claude session + an ancient standalone running ghost to test split status & filtering
now_ts="$(date +%s)"
old_ts=$(( now_ts - 50000 ))
jq -n --argjson u "$now_ts" \
  '{state:"running",cwd:"/tmp/cproj",project:"cproj",tmux_pane:"",tmux_session:"cproj",tmux_window:"1",tmux_window_name:"main",agent:"claude",updated:$u}' \
  > "$FAKE_HOME/.agent/session-monitor/claude-live.json"
jq -n --argjson u "$old_ts" \
  '{state:"running",cwd:"/tmp/ghost",project:"ghost",tmux_pane:"",tmux_session:"",tmux_window:"",tmux_window_name:"",agent:"claude",updated:$u}' \
  > "$FAKE_HOME/.agent/session-monitor/claude-ghost.json"

list_out="$(HOME="$FAKE_HOME" TMUX="" HUB_HOSTS="" bash "$SESSIONS" --list 2>&1)"
printf '%s' "$list_out" | grep -q '\[A\]' &&
  pass "agent-sessions labels agy sessions as [A]" ||
  bad "agent-sessions label: '$list_out'"

only_agy="$(HOME="$FAKE_HOME" TMUX="" HUB_HOSTS="" bash "$SESSIONS" --list "" agy 2>&1)"
if printf '%s' "$only_agy" | grep -q '\[A\]' &&
  ! printf '%s' "$only_agy" | grep -q '\[C\]'; then
  pass "agent-sessions filters by agent type (agy vs claude)"
else
  bad "agent-sessions agent filter: '$only_agy'"
fi

status_out="$(HOME="$FAKE_HOME" TMUX="" HUB_HOSTS="" bash "$SESSIONS" --status 2>&1)"
if printf '%s' "$status_out" | grep -q 'C#\[default\]' &&
  printf '%s' "$status_out" | grep -q 'A#\[default\]' &&
  printf '%s' "$status_out" | grep -q '●1'; then
  pass "agent-sessions --status splits C and A counts and drops ancient standalone ghosts"
else
  bad "agent-sessions --status output: '$status_out'"
fi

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
if grep -q 'antigravity/GEMINI\.md' "$LINK_SH" &&
  grep -q 'antigravity/config/hooks\.json' "$LINK_SH" &&
  grep -q 'antigravity/config/skills\.json' "$LINK_SH" &&
  grep -q 'antigravity/config/mcp_config\.json' "$LINK_SH" &&
  grep -q 'antigravity/config/skills/' "$LINK_SH" &&
  ! grep -q 'link "\.gemini/' "$LINK_SH"; then
  pass "link.sh links antigravity/ sources into ~/.gemini/ without legacy .gemini/ repo paths"
else
  bad "link.sh not updated to antigravity/ directory"
fi

ALIASES="$ROOT/shell/ai-cli-aliases.zsh"
if zsh -n "$ALIASES" 2>/dev/null &&
  zsh -c "source '$ALIASES'; alias aai >/dev/null && ! alias gai >/dev/null 2>&1 && typeset -f aproj aagent aagent-feat >/dev/null && ! typeset -f gproj >/dev/null 2>&1 && printenv AGENT_CLI_DEV_TOOL >/dev/null" 2>/dev/null; then
  pass "ai-cli-aliases.zsh defines exported agy helpers and retires legacy gemini aliases"
else
  bad "ai-cli-aliases.zsh missing exported agy helpers or still defines legacy gemini aliases"
fi

SIDEKICK="$ROOT/nvim/lua/plugins/sidekick.lua"
TODO_ISSUE="$ROOT/nvim/lua/util/todo-issue.lua"
if grep -q 'cmd = { "agy" }' "$SIDEKICK" &&
  grep -q 'AGENT_CLI_DEV_TOOL' "$SIDEKICK" &&
  ! grep -q 'name = "claude"' "$SIDEKICK" &&
  grep -q 'sidekick\.cli' "$TODO_ISSUE" &&
  ! grep -q 'require, "claudecode"' "$TODO_ISSUE"; then
  pass "Neovim sidekick.lua and todo-issue.lua support agy and active tool selection"
else
  bad "Neovim sidekick.lua or todo-issue.lua still hardcoded to claudecode/claude"
fi

if grep -q 'AGENT_CLI_DEV_TOOL' "$ROOT/tmux/tmux.conf" &&
  grep -q 'AGENT_CLI_DEV_TOOL' "$ROOT/tmux/tmux.reset.conf"; then
  pass "tmux propagates AGENT_CLI_DEV_TOOL for prefix+f and prefix+A"
else
  bad "tmux missing AGENT_CLI_DEV_TOOL propagation"
fi

SESSIONIZER="$ROOT/scripts/sessionizer.sh"
if grep -q 'feature branch (%s)' "$SESSIONIZER" &&
  grep -q '"(claude)"' "$SESSIONIZER" &&
  grep -q '"(agy)"' "$SESSIONIZER" &&
  grep -q 'pick_agent' "$SESSIONIZER" &&
  grep -q 'active:' "$SESSIONIZER"; then
  pass "sessionizer.sh offers claude/agy feature & session choice and tags active sessions by agent"
else
  bad "sessionizer.sh missing claude/agy choice or active agent tags"
fi

echo
[ "$fail" = 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit "$fail"

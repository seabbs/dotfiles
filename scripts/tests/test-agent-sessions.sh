#!/bin/bash
# Checks agent-sessions.sh: which sessions count as stale, their order, and
# that a message is only typed where an agent will read it.
# Runs on its own tmux server with its own HOME.
# Usage: test-agent-sessions.sh
set -uo pipefail
S="$(cd "$(dirname "$0")/.." && pwd)/agent-sessions.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/as-test.XXXXXX")"
L="as-test-$$"
trap 'tmux -L "$L" kill-server 2>/dev/null; rm -rf "$WORK"' EXIT
export HOME="$WORK"
D="$HOME/.agent/session-monitor"; mkdir -p "$D"
tmux -L "$L" -f /dev/null new-session -d -s a -x 80 -y 10 cat
tmux -L "$L" new-window -d -t a: 'bash --norc'
TMUX="$(tmux -L "$L" display-message -p -t a '#{socket_path}'),1,0"
export TMUX
agent_pane=$(tmux list-panes -t a:0 -F '#{pane_id}')
shell_pane=$(tmux list-panes -t a:1 -F '#{pane_id}')
now=$(date +%s); fails=0
rec() {  # id state pane age
  printf '{"state":"%s","cwd":"/tmp","project":"%s","tmux_pane":"%s",' \
    "$2" "$1" "$3" >"$D/$1.json"
  printf '"tmux_session":"","tmux_window":"","updated":%d}' $((now - $4)) \
    >>"$D/$1.json"
}
check() {
  if [ "$2" = "$3" ]; then echo "ok   $1"; else
    echo "FAIL $1: got '$2', want '$3'"; fails=$((fails + 1)); fi
}
ids() { bash "$S" --list "$1" | awk -F'\t' '{printf "%s ", $NF}'; }

rec work running "$agent_pane" 5
rec ask permission "$agent_pane" 9
rec turn waiting "$agent_pane" 30
rec dead running "$agent_pane" 90000   # killed mid-turn, never said so
rec gone running "${agent_pane}0" 5    # %0 must not match %00
rec shell waiting "$shell_pane" 5
rec nopane running "" 6                # empty tmux fields must not shift age
check "your move leads, dead ones last" "$(ids "")" \
  "ask shell turn work nopane gone dead "
check "needs" "$(ids needs)" "ask shell turn "
check "stale" "$(ids stale)" "gone dead "
check "age with no tmux" \
  "$(bash "$S" --list | awk -F'\t' '$NF == "nopane" {print ($4 + 0 < 60)}')" 1
msg=$(printf 'a; $HOME "q"' | base64)
check "sends to an agent" "$(bash "$S" --send turn "$msg")" sent
sleep 0.3
check "typed as written" "$(tmux capture-pane -p -t a:0 | sed -n 1p)" \
  'a; $HOME "q"'
for id in ask shell gone none; do
  bash "$S" --send "$id" "$msg" >/dev/null && r=sent || r=refused
  check "refuses $id" "$r" refused
done
# From the project picker: the agent of a session or window.
rm "$D/ask.json"
check "finds a session's agent" "$(bash "$S" --find a 0)" work
check "no agent in that window" "$(rm "$D/shell.json"; bash "$S" --find a 1)" ""
tmux send-keys -t a:0 -R; tmux clear-history -t a:0
bash "$S" --session say home a 0 <<< 'hello there' >/dev/null
sleep 0.3
check "messages it" \
  "$(tmux capture-pane -p -t a:0 | grep -c '^hello there')" 2
rec ask permission "$agent_pane" 9; rec shell waiting "$shell_pane" 5
# Reading back: what was typed and said, not tool output or hook text.
mkdir -p "$HOME/.claude/projects/x"
printf '%s\n' \
  '{"type":"user","message":{"content":"fix it"}}' \
  '{"type":"user","message":{"content":"<hook>no</hook>"}}' \
  '{"type":"assistant","message":{"content":[{"type":"text","text":"on it"},{"type":"tool_use","name":"Bash","input":{"description":"look"}}]}}' \
  '{"type":"user","message":{"content":[{"type":"tool_result","content":"noise"}]}}' \
  > "$HOME/.claude/projects/x/talk.jsonl"
check "reads a conversation" \
  "$(bash "$S" --read talk | sed $'s/\033\\[[0-9;]*m//g' | xargs)" \
  "❯ fix it on it · Bash look"
# The list reloads for a change of state, not for a second passing.
mkdir -p "$HOME/.cache"; echo live > "$HOME/.cache/agent-filter"
echo home > "$HOME/.cache/agent-host"
bash "$S" --tick >/dev/null
check "no reload when nothing changed" "$(bash "$S" --tick)" ""
rec work waiting "$agent_pane" 5
check "reload when a state changes" \
  "$(bash "$S" --tick | grep -c reload-sync)" 1
rec work running "$agent_pane" 5
# A pane back at a shell for over a minute, or now another session's, has no
# agent in it. Outside tmux, agy is a subagent.
raw() {  # id json
  printf '{"state":"waiting","cwd":"/tmp","project":"p",%s}' "$2" >"$D/$1.json"
}
raw quit "\"tmux_pane\":\"$shell_pane\",\"updated\":$((now - 300))"
raw moved "\"tmux_pane\":\"$agent_pane\",\"tmux_session\":\"old\",\"updated\":$now"
raw sub "\"agent\":\"agy\",\"tmux_pane\":\"\",\"updated\":$now"
raw agy "\"agent\":\"agy\",\"tmux_pane\":\"$agent_pane\",\"updated\":$now"
check "quit, moved and subagent are stale" \
  "$(ids stale | tr ' ' '\n' | sort | xargs)" "dead gone moved quit sub"
check "one agent only" "$(bash "$S" --list live agy | awk -F'\t' '{print $NF}')" agy
rm -f "$D"/{quit,moved,sub,agy}.json
bash "$S" --purge >/dev/null
check "purge removes only stale" "$(ids "")" "ask shell turn work nopane "
[ "$fails" -eq 0 ] && echo "all passed"
exit "$fails"

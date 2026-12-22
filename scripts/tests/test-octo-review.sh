#!/usr/bin/env bash
# Checks where octo-review.sh opens a PR: in the project's own tmux session,
# started if need be, with the repo cloned first when it is not here. gh, tmux
# and tmuxinator are stubs that record their calls. Usage: test-octo-review.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$(dirname "$HERE")/octo-review.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/octo-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/Some.jl/.git"

cat > "$WORK/bin/tmux" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$1" in
  has-session) [ "$3" = "=${LIVE:-none}" ] || [ -e "$CALLS.started" ] ;;
  list-windows) printf '%b' "${WINDOWS:-}" ;;
esac
STUB
cat > "$WORK/bin/tmuxinator" <<'STUB'
#!/usr/bin/env bash
echo "tmuxinator $*" >> "$CALLS"
[ -z "${BROKEN:-}" ] && touch "$CALLS.started"
STUB
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >> "$CALLS"
[ -z "${NOCLONE:-}" ] && mkdir -p "$4/.git"
STUB
chmod +x "$WORK"/bin/*
mkdir -p "$WORK/code/EpiAware"

fails=0
run() {  # sets $calls; env in front selects the tmux state
  : > "$WORK/calls"; rm -f "$WORK/calls.started"
  env PATH="$WORK/bin:$PATH" CALLS="$WORK/calls" TMUX=x HOME="$WORK" "$@" \
    bash "$SCRIPT" EpiAware/Some.jl 7 "${DIR-$WORK/Some.jl}" "${MODE-review}"
  calls="$(cat "$WORK/calls")"
}
has() {
  if grep -qF -- "$2" <<<"$calls"; then echo "ok   $1"
  else echo "FAIL $1"; printf '%s\n' "$calls"; fails=$((fails + 1)); fi
}
hasnt() {
  if grep -qF -- "$2" <<<"$calls"; then
    echo "FAIL $1"; printf '%s\n' "$calls"; fails=$((fails + 1))
  else echo "ok   $1"; fi
}

run LIVE=Some_jl GHD_CLIENT=/dev/tty9
has "opens in the project's session" "new-window -t =Some_jl: -c $WORK/Some.jl -n review-7"
has "moves the client that opened the dash" "switch-client -c /dev/tty9 -t =Some_jl"
has "closes the popup" "display-popup -C -c /dev/tty9"

run LIVE=Some_jl
has "without the dash, moves this client" "switch-client -t =Some_jl"
hasnt "without the dash, leaves popups alone" "display-popup"

run LIVE=Some_jl WINDOWS='1 main\n2 review-77\n4 review-7\n'
has "goes back to a review already open" "select-window -t =Some_jl:4"
hasnt "does not open it twice" "new-window"

run LIVE=other GHD_CLIENT=/dev/tty9
has "no session: starts one" "tmuxinator start project Some_jl $WORK/Some.jl --no-attach"
has "no session: opens in the new one" "new-window -t =Some_jl: "

run LIVE=other BROKEN=1 GHD_CLIENT=/dev/tty9 2>/dev/null
has "cannot start one: opens where you are" "new-window -c $WORK/Some.jl -n review-7"
hasnt "cannot start one: does not move you" "switch-client"

DIR="" run LIVE=other GHD_CLIENT=/dev/tty9 2>/dev/null
has "not here: cloned into its folder" "gh repo clone EpiAware/Some.jl $WORK/code/EpiAware/Some.jl"
has "not here: then opens in its own session" "tmuxinator start project Some_jl $WORK/code/EpiAware/Some.jl"

rm -rf "$WORK/code/EpiAware/Some.jl"
DIR="" run LIVE=other NOCLONE=1 GHD_CLIENT=/dev/tty9 2>/dev/null
has "clone fails: says so" "display-message could not clone"
hasnt "clone fails: opens nothing" "new-window"

MODE=issue run LIVE=Some_jl GHD_CLIENT=/dev/tty9
has "an issue opens as an issue" "-n issue-7 nvim -c Octo\\ issue\\ edit\\ 7"

[ "$fails" -eq 0 ] && echo "all pass"
exit "$fails"

#!/usr/bin/env bash
# Checks where octo-review.sh opens a PR: in the project's own tmux session if
# there is one, else in the session you are in. tmux is a stub that records
# its calls. Usage: test-octo-review.sh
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
  has-session) [ "$3" = "=${LIVE:-none}" ] ;;
  list-windows) printf '%b' "${WINDOWS:-}" ;;
esac
STUB
chmod +x "$WORK/bin/tmux"

fails=0
run() {  # sets $calls; env in front selects the tmux state
  : > "$WORK/calls"
  env PATH="$WORK/bin:$PATH" CALLS="$WORK/calls" TMUX=x HOME="$WORK" "$@" \
    bash "$SCRIPT" EpiAware/Some.jl 7 "$WORK/Some.jl" review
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
has "no session: opens where you are" "new-window -c $WORK/Some.jl -n review-7"
hasnt "no session: does not move you" "switch-client"
has "no session: closes the popup" "display-popup -C -c /dev/tty9"

[ "$fails" -eq 0 ] && echo "all pass"
exit "$fails"

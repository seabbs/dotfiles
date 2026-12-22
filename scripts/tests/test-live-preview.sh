#!/usr/bin/env bash
# Checks live-preview.pl: frames fit the preview, and only changes are drawn.
# Usage: test-live-preview.sh
set -uo pipefail
P="$(cd "$(dirname "$0")/.." && pwd)/live-preview.pl"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/live-preview.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
export XDG_CACHE_HOME="$WORK" FZF_PREVIEW_LINES=6 FZF_PREVIEW_COLUMNS=10
fails=0
check() {
  if [ "$2" = "$3" ]; then echo "ok   $1"
  else echo "FAIL $1: got '$2', want '$3'"; fails=$((fails + 1)); fi
}
plain() { sed $'s/\033\\[[0-9;]*[mJH]//g'; }
draws() { grep -o $'\033\\[2J' | wc -l | tr -d ' '; }
frame() { printf '%s\n\036\n%s\n\f' "$1" "$2"; }

check "header stays, newest rows show" \
  "$(frame top $'1\n2\n3\n4\n5\n6\n\n\n' | "$P" a | plain | xargs)" \
  "top ────────── 3 4 5 6"
check "same screen drawn once" \
  "$({ frame t x; frame t x; frame t x; } | "$P" b | draws)" 1
check "a change is drawn" "$({ frame t x; frame t y; } | "$P" c | draws)" 2
check "last screen shows at once" "$("$P" c < /dev/null | plain | tail -1)" y
check "long text wraps" "$(frame t abcdefghijkl | "$P" d | plain | tail -2 | xargs)" \
  "abcdefghij kl"
check "rules shrink instead" \
  "$(frame t ──────────────── | "$P" e | plain | wc -l | tr -d ' ')" 2
check "wide characters count double" \
  "$(frame t 日本語日本語 | "$P" f | plain | tail -2 | xargs)" "日本語日本 語"
check "colour carries over a wrap" \
  "$(frame t $'\033[31mabcdefghijkl' | "$P" g | tail -1)" $'\033[31mkl\033[0m'
check "no screen, just text" "$(printf 'gone\n\f' | "$P" h | plain)" gone
[ "$fails" -eq 0 ] && echo "all pass"
exit "$fails"

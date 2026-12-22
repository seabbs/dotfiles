#!/usr/bin/env bash
# Checks the config gh-dash.sh opens with: All first for one repo, untouched
# otherwise. gh is a stub. Usage: test-gh-dash.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/gh-dash-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/repo" "$WORK/cache" "$WORK/plain"
printf '#!/bin/sh\n[ "$1" = auth ] && echo t || echo "$@"\n' > "$WORK/bin/gh"
chmod +x "$WORK/bin/gh"
git init -q "$WORK/repo"
git -C "$WORK/repo" remote add origin https://github.com/o/r.git
fails=0
check() {
  if [ "$2" = "$3" ]; then echo "ok   $1"
  else echo "FAIL $1: got '$2', want '$3'"; fails=$((fails + 1)); fi
}
run() {
  env -u GHD_REPO PATH="$WORK/bin:$PATH" XDG_CACHE_HOME="$WORK/cache" \
    GH_DASH_CONFIG="$ROOT/gh/dash.yml" bash "$ROOT/scripts/gh-dash.sh" "$1"
}
one="$WORK/cache/gh-dash-repo.yml"
titles() { awk '/^[a-z]/ { s = $1 } /- title:/ { print s, $3 }' "$1"; }
check "all repos: the config as it is" "$(run "$WORK/plain")" "dash"
check "one repo: its own config" "$(run "$WORK/repo")" "dash --config $one"
check "PRs open on All" \
  "$(titles "$one" | grep prSections | head -2 | xargs)" \
  "prSections: All prSections: Review"
check "issues open on All" \
  "$(titles "$one" | grep issuesSections | head -2 | xargs)" \
  "issuesSections: All issuesSections: Tagged"
check "nothing lost or added" "$(sort "$one" | cksum)" \
  "$(sort "$ROOT/gh/dash.yml" | cksum)"
[ "$fails" -eq 0 ] && echo "all pass"
exit "$fails"

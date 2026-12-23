#!/usr/bin/env bash
# Checks the config gh-dash.sh opens with: other people's work first, across
# your orgs or, for one repo, without them. gh is a stub. Usage: test-gh-dash.sh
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
first() {  # FILE SECTIONS: the first tab, title and filters
  awk -v s="$2:" '$1 == s { on = 1; next } on && /title:/ && n++ { exit }
    on' "$1" | xargs
}
check "all repos: the config as it is" "$(run "$WORK/plain")" "dash"
check "one repo: its own config" "$(run "$WORK/repo")" "dash --config $one"
has() { grep -qF -- "$2" <<< "$1" && echo yes || echo no; }
for s in prSections issuesSections; do
  all="$(first "$ROOT/gh/dash.yml" "$s")"; here="$(first "$one" "$s")"
  check "$s open on From Others" "$(has "$all" "title: From Others")" yes
  check "$s: not your own" "$(has "$all" "-author:@me")" yes
  check "$s: not the bot's" "$(has "$all" "-author:seabbs-bot")" yes
  check "$s: across the orgs" "$(has "$all" " org:epinowcast")" yes
  check "$s: one repo is the same without the orgs" "$here" \
    "$(sed -E 's/ (user|org):[^ ]+//g' <<< "$all")"
done
check "only that filter differs" \
  "$(diff "$ROOT/gh/dash.yml" "$one" | grep -c '^>')" 2
[ "$fails" -eq 0 ] && echo "all pass"
exit "$fails"

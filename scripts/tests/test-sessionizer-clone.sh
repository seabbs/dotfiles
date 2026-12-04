#!/bin/bash
# Checks that a repo living only on a hub can be brought home.
#
# Scoped "all" the picker shows such a repo and opening it opens it on the
# hub, which is the point of the cross-host open. Scoped "home" the row used
# to vanish, because home means local and the repo is not local yet, so there
# was no way to say "bring it here". Verifies:
#
#   1. scoped home, a hub-only repo appears as a [clone] row.
#   2. scoped all, it does not: it already has a plain row that opens it on
#      the hub, and two rows for one repo is worse than none.
#   3. a repo that is here under a different spelling is not offered. archie
#      holds ComposableRecurrences and this machine holds
#      ComposableRecurrences.jl, and they are the same repo.
#   4. the clone uses the slug from the hub clone's own origin, not its path,
#      so ComposableRecurrences on the hub clones as ComposableRecurrences.jl.
#   5. it lands under the matching org directory, and the session is created
#      at the clone, not at the hub.
#   6. a failed clone says so and starts no session.
#
# Usage: test-sessionizer-clone.sh [path-to-scripts-dir]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC_SCRIPTS="${1:-$(dirname "$HERE")}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/sz-test.XXXXXX")"
[ -n "${SZ_TEST_KEEP:-}" ] || trap 'rm -rf "$WORK"' EXIT

HOMEDIR="$WORK/home"
CODE="$HOMEDIR/code"
mkdir -p "$CODE/EpiAware" "$CODE/seabbs" "$HOMEDIR/.cache/sessionizer" \
         "$WORK/bin"
cp "$SRC_SCRIPTS/sessionizer.sh" "$WORK/sessionizer.sh"
chmod +x "$WORK/sessionizer.sh"

# Already here, under the GitHub spelling. The hub spells it without .jl.
mkdir -p "$CODE/EpiAware/ComposableTuringIDModels.jl"

CACHE="$HOMEDIR/.cache/sessionizer"
cat > "$CACHE/archie-projects" <<'P'
EpiAware/ComposableRecurrences
EpiAware/ComposableTuringIDModels
seabbs/dotfiles
P

# The upstream the stub clones from, so a clone that is asked for really
# produces a repo and one that is not asked for cannot accidentally work.
UPSTREAM="$WORK/upstream.git"
git init -q --bare -b main "$UPSTREAM"
seed="$WORK/seed"
git init -q -b main "$seed"
echo 'module ComposableRecurrences end' > "$seed/src.jl"
git -C "$seed" -c user.name=t -c user.email=t@t add -A
git -C "$seed" -c user.name=t -c user.email=t@t commit -qm init
git -C "$seed" push -q "$UPSTREAM" main

# ssh: answers the one origin lookup bring_home makes.
cat > "$WORK/bin/ssh" <<'SSH'
#!/bin/bash
echo "ssh $*" >> "$SZ_CALLS"
case "$*" in
  *"ComposableRecurrences remote get-url origin"*)
    echo "https://github.com/EpiAware/ComposableRecurrences.jl.git" ;;
  *"remote get-url origin"*) exit 1 ;;
esac
exit 0
SSH

# git: everything real except a clone, which is redirected to the local
# upstream so the test never reaches the network. The URL is still logged, so
# the assertion is on what the script asked GitHub for.
cat > "$WORK/bin/git" <<'GIT'
#!/bin/bash
if [ "$1" = "clone" ]; then
  echo "git $*" >> "$SZ_CALLS"
  [ -n "${SZ_CLONE_FAILS:-}" ] && exit 1
  exec /usr/bin/git clone --quiet "$SZ_UPSTREAM" "${!#}"
fi
exec /usr/bin/git "$@"
GIT

cat > "$WORK/bin/tmux" <<'TMUX'
#!/bin/bash
echo "tmux $*" >> "$SZ_CALLS"
[ "$1" = "has-session" ] && exit 1
exit 0
TMUX

cat > "$WORK/bin/tmuxinator" <<'TMUXI'
#!/bin/bash
echo "tmuxinator $*" >> "$SZ_CALLS"
exit 0
TMUXI

chmod +x "$WORK/bin"/*

export SZ_CALLS="$WORK/calls.log"
export SZ_UPSTREAM="$UPSTREAM"
: > "$SZ_CALLS"

fail=0
pass() { echo "PASS: $1"; }
bad()  { echo "FAIL: $1"; fail=1; }

# The script needs bash 4 (declare -A, ${x,,}) and resolves it through
# PATH, so the modern bash this test was started with has to stay on it.
BASH_DIR="$(dirname "$(command -v bash)")"

sz() {
  env HOME="$HOMEDIR" CODE_DIR="$CODE" HUB_HOSTS=archie \
    PATH="$WORK/bin:$BASH_DIR:/usr/bin:/bin" \
    "$WORK/sessionizer.sh" "$@"
}

echo home > "$HOMEDIR/.cache/sessionizer-host"
out="$(sz --list-clonable 2>/dev/null)"

grep -q '^\[clone\] EpiAware/ComposableRecurrences$' <<< "$out" \
  && pass "a hub-only repo is offered while scoped home" \
  || bad "the hub-only repo was not offered: $out"

grep -q 'ComposableTuringIDModels' <<< "$out" \
  && bad "a repo already here under its .jl name was offered again" \
  || pass "a repo here under a different spelling is not offered"

echo all > "$HOMEDIR/.cache/sessionizer-host"
if [ -z "$(sz --list-clonable 2>/dev/null)" ]; then
  pass "no [clone] rows while scoped all"
else
  bad "scoped all offered clone rows as well as plain ones"
fi

echo home > "$HOMEDIR/.cache/sessionizer-host"
: > "$SZ_CALLS"
sz --bring-home EpiAware/ComposableRecurrences >/dev/null 2>&1
rc=$?

[ "$rc" -eq 0 ] \
  && pass "bringing a hub-only repo home succeeds" \
  || bad "bring-home exited $rc"

if grep -q 'git clone https://github.com/EpiAware/ComposableRecurrences.jl.git' \
  "$SZ_CALLS"; then
  pass "the clone uses the slug from the hub clone's origin"
else
  bad "wrong clone URL: $(grep '^git clone' "$SZ_CALLS")"
fi

if [ -d "$CODE/EpiAware/ComposableRecurrences.jl/.git" ]; then
  pass "it lands under the matching org directory"
else
  bad "not cloned to EpiAware/: $(ls "$CODE/EpiAware")"
fi

if grep -q "tmuxinator start project ComposableRecurrences_jl \
$CODE/EpiAware/ComposableRecurrences.jl" "$SZ_CALLS"; then
  pass "the session is created at the clone"
else
  bad "session not started at the clone: $(grep tmuxinator "$SZ_CALLS")"
fi

# The scope is reset to home, so the window step does not look on the hub.
[ "$(cat "$HOMEDIR/.cache/sessionizer-host")" = "home" ] \
  && pass "the picker stays scoped home afterwards" \
  || bad "scope left at $(cat "$HOMEDIR/.cache/sessionizer-host")"

rm -rf "$CODE/EpiAware/ComposableRecurrences.jl"
: > "$SZ_CALLS"
SZ_CLONE_FAILS=1 sz --bring-home EpiAware/ComposableRecurrences \
  >/dev/null 2>&1
rc=$?
if [ "$rc" -ne 0 ] && ! grep -q 'tmuxinator' "$SZ_CALLS"; then
  pass "a failed clone starts no session"
else
  bad "a failed clone was treated as success (rc=$rc)"
fi

if grep -q 'clone of EpiAware/ComposableRecurrences.jl failed' \
  "$HOMEDIR/.cache/sessionizer/errors.log" 2>/dev/null; then
  pass "a failed clone is logged"
else
  bad "nothing logged: $(cat "$HOMEDIR/.cache/sessionizer/errors.log" \
    2>/dev/null)"
fi

echo
[ "$fail" -eq 0 ] && echo "all sessionizer clone checks passed" \
  || echo "sessionizer clone checks FAILED"
exit "$fail"

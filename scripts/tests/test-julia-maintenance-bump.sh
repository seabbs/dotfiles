#!/bin/bash
# Checks that a juliaup minor bump repopulates the default environment.
#
# The default channel is `release`, which moves on its own. When it crosses
# a minor version Julia starts using a new default environment and every
# REPL package is left behind in the old one. That used to surface only as
# startup.jl printing "N REPL package(s) not loaded" at the next REPL, with
# a by-hand fix. Verifies:
#
#   1. a first run with no stamp repopulates and records the version.
#   2. a second run at the same version does not repopulate. Running
#      setup-packages.jl every morning would resolve the whole default
#      environment daily for nothing.
#   3. a run after the minor moved repopulates again and restamps.
#   4. a failed setup-packages.jl leaves no stamp, so the next run retries
#      rather than recording a move it did not finish.
#
# Usage: test-julia-maintenance-bump.sh [path-to-scripts-dir]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC_SCRIPTS="${1:-$(dirname "$HERE")}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/jm-test.XXXXXX")"
[ -n "${JM_TEST_KEEP:-}" ] || trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/scripts" "$WORK/julia" "$WORK/bin" "$WORK/home/code"
cp "$SRC_SCRIPTS/julia-maintenance.sh" "$WORK/scripts/"
chmod +x "$WORK/scripts/julia-maintenance.sh"
echo '# stub' > "$WORK/julia/setup-packages.jl"

cat > "$WORK/bin/julia" <<'JULIA'
#!/bin/bash
if [ "${1:-}" = "--version" ]; then
  echo "julia version ${JM_MINOR:-1.13}.4"; exit 0
fi
if [ "${1:-}" = "-e" ]; then
  case "${2:-}" in
    *VERSION.major*) printf '%s' "${JM_MINOR:-1.13}"; exit 0 ;;
    *) exit 0 ;;
  esac
fi
echo "setup-packages $*" >> "$JM_CALLS"
[ -n "${JM_SETUP_FAILS:-}" ] && exit 1
exit 0
JULIA

printf '#!/bin/bash\nexit 0\n' > "$WORK/bin/juliaup"
printf '#!/bin/bash\nexit 0\n' > "$WORK/bin/flock"
chmod +x "$WORK/bin"/*

STAMP="$WORK/home/.local/share/julia-maintenance/julia-minor"
export JM_CALLS="$WORK/calls.log"

fail=0
pass() { echo "PASS: $1"; }
bad()  { echo "FAIL: $1"; fail=1; }

run() {
  : > "$JM_CALLS"
  env HOME="$WORK/home" PATH="$WORK/bin:/usr/bin:/bin" "$@" \
    "$WORK/scripts/julia-maintenance.sh" >/dev/null 2>&1
}

run env JM_MINOR=1.13
if grep -q 'setup-packages' "$JM_CALLS" && [ "$(cat "$STAMP" 2>/dev/null)" = "1.13" ]; then
  pass "a first run repopulates and stamps the version"
else
  bad "first run did not repopulate: $(cat "$JM_CALLS") stamp=$(cat "$STAMP" 2>/dev/null)"
fi

run env JM_MINOR=1.13
if grep -q 'setup-packages' "$JM_CALLS"; then
  bad "repopulated again at an unchanged version"
else
  pass "an unchanged version does not repopulate"
fi

run env JM_MINOR=1.14
if grep -q 'setup-packages' "$JM_CALLS" && [ "$(cat "$STAMP" 2>/dev/null)" = "1.14" ]; then
  pass "a minor bump repopulates and restamps"
else
  bad "the bump was missed: $(cat "$JM_CALLS") stamp=$(cat "$STAMP" 2>/dev/null)"
fi

run env JM_MINOR=1.15 JM_SETUP_FAILS=1
if [ "$(cat "$STAMP" 2>/dev/null)" = "1.14" ]; then
  pass "a failed repopulate leaves the old stamp, so it retries"
else
  bad "a failed repopulate stamped anyway: $(cat "$STAMP" 2>/dev/null)"
fi

run env JM_MINOR=1.15
if grep -q 'setup-packages' "$JM_CALLS"; then
  pass "the retry happens on the next run"
else
  bad "the failed move was never retried"
fi

echo
[ "$fail" -eq 0 ] && echo "all julia-maintenance bump checks passed" \
  || echo "julia-maintenance bump checks FAILED"
exit "$fail"

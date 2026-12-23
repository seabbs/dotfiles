#!/usr/bin/env bash
# Runs cloud/environment/personal.sh against local copies in a throwaway
# home. Usage: test-cloud-personal.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/cloud-personal.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
fails=0
check() {
  if [ "$2" = "$3" ]; then echo "ok   $1"
  else echo "FAIL $1: got '$2', want '$3'"; fails=$((fails + 1)); fi
}
mkdir -p "$WORK/raw" "$WORK/skills/plugins"/{a/skills/one,a/agents,b/skills/two,pi/skills/three}
echo "rules" > "$WORK/raw/CLAUDE.md"
for f in a/skills/one b/skills/two pi/skills/three; do
  echo x > "$WORK/skills/plugins/$f/SKILL.md"
done
echo x > "$WORK/skills/plugins/a/agents/helper.md"
git -C "$WORK/skills" init -q
git -C "$WORK/skills" add -A
git -C "$WORK/skills" -c user.name=t -c user.email=t@t commit -qm x
mkdir -p "$WORK/epi/skills"/{rt,one}
echo x > "$WORK/epi/skills/rt/SKILL.md"
echo theirs > "$WORK/epi/skills/one/SKILL.md"
git -C "$WORK/epi" init -q
git -C "$WORK/epi" add -A
git -C "$WORK/epi" -c user.name=t -c user.email=t@t commit -qm x
run() {  # home skills-url [epiaware-url]
  HOME="$1" PERSONAL_RAW="file://$WORK/raw" PERSONAL_SKILLS="$2" \
    PERSONAL_EPIAWARE="${3:-file://$WORK/epi}" \
    bash "$ROOT/cloud/environment/personal.sh" 2>/dev/null
}
mkdir "$WORK/h1" "$WORK/h2" "$WORK/h3" "$WORK/h4"
run "$WORK/h1" "file://$WORK/skills" >/dev/null
check "CLAUDE.md" "$(cat "$WORK/h1/.claude/CLAUDE.md")" rules
check "both sets of skills, without pi's" \
  "$(ls "$WORK/h1/.claude/skills" | xargs)" "one rt two"
check "agents" "$(ls "$WORK/h1/.claude/agents")" helper.md
out="$(run "$WORK/h2" "file://$WORK/none")"
check "no skills still exits 0" "$?" 0
check "and says so" "$(grep -c 'could not clone' <<< "$out")" 1
check "one set failing leaves the other" "$(ls "$WORK/h2/.claude/skills" | xargs)" \
  "one rt"
check "Sam's skill wins over one of the same name" \
  "$(cat "$WORK/h1/.claude/skills/one/SKILL.md")" x
out="$(run "$WORK/h4" "file://$WORK/skills" "file://$WORK/skills")"
check "a repo laid out differently is reported" "$?$(
  grep -c 'could not get the EpiAware' <<< "$out")" 01
mkdir "$WORK/h3/.claude"; echo mine > "$WORK/mine"
ln -s "$WORK/mine" "$WORK/h3/.claude/CLAUDE.md"
run "$WORK/h3" "file://$WORK/skills" >/dev/null
check "a linked CLAUDE.md is left alone" "$(cat "$WORK/mine")" mine
[ "$fails" -eq 0 ] && echo "all pass"
exit "$fails"

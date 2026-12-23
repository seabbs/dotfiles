#!/usr/bin/env bash
# personal.sh — give a cloud session Sam's CLAUDE.md, skills and agents,
# and the EpiAware skills.
#
# A cloud session reads nothing from ~/.claude on Sam's machines. This puts
# the public copies in the container's own ~/.claude. Run it from the setup
# script of an environment Sam works in, after setup.sh:
#
#   raw=https://raw.githubusercontent.com/seabbs/dotfiles/main/cloud
#   curl -fsSL $raw/environment/setup.sh | bash
#   curl -fsSL $raw/environment/personal.sh | bash
#
# Leave it out of the worker's and reviewer's environment. Their prompts are
# the whole of their instructions, and this would add to them.
#
# It never fails the setup: a session without these is still usable.

set -uo pipefail

RAW="${PERSONAL_RAW:-https://raw.githubusercontent.com/seabbs/claude/main}"
SKILLS="${PERSONAL_SKILLS:-https://github.com/seabbs/skills}"
EPIAWARE="${PERSONAL_EPIAWARE:-https://github.com/EpiAware/skills}"
DEST="$HOME/.claude"

log() { printf 'personal.sh: %s\n' "$*"; }

# On Sam's machines these are links into dotfiles, so writing here would
# edit the repo.
if [ -L "$DEST/CLAUDE.md" ]; then
  log "$DEST/CLAUDE.md is a link, so this is not a cloud session. Stopping."
  exit 0
fi
mkdir -p "$DEST/skills" "$DEST/agents"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

if curl -fsSL "$RAW/CLAUDE.md" -o "$tmp/CLAUDE.md" && [ -s "$tmp/CLAUDE.md" ]
then
  cp "$tmp/CLAUDE.md" "$DEST/CLAUDE.md"
  log "CLAUDE.md written"
else
  log "could not fetch CLAUDE.md"
fi

# A clone, because GitHub's proxy in a cloud session refuses archives of
# repositories the session was not started on.
if GIT_TERMINAL_PROMPT=0 git clone -q --depth 1 "$SKILLS" "$tmp/skills"; then
  for plugin in "$tmp"/skills/plugins/*/; do
    # The pi plugin is for another agent.
    [ "$(basename "$plugin")" = pi ] && continue
    for kind in skills agents; do
      [ -d "$plugin$kind" ] && cp -R "$plugin$kind/." "$DEST/$kind/"
    done
  done
else
  log "could not clone the skills. Add the seabbs/skills marketplace at"
  log "https://claude.ai/customize/plugins instead."
fi

# Sam's own skill wins when both have one of the same name.
if GIT_TERMINAL_PROMPT=0 git clone -q --depth 1 "$EPIAWARE" "$tmp/epiaware" \
  && [ -d "$tmp/epiaware/skills" ]
then
  for skill in "$tmp"/epiaware/skills/*/; do
    name="$(basename "$skill")"
    [ -e "$DEST/skills/$name" ] || cp -R "$tmp/epiaware/skills/$name" \
      "$DEST/skills/"
  done
else
  log "could not get the EpiAware skills"
fi
log "$(find "$DEST/skills" -name SKILL.md | wc -l | tr -d ' ') skills"
exit 0

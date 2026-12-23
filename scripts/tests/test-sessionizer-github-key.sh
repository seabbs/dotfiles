#!/bin/bash
# Checks what C-g does in the session picker: your repos first, then all of
# GitHub on a second press, which it tells apart by the prompt fzf passes.
#
# Usage: test-sessionizer-github-key.sh [path-to-scripts-dir]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="${1:-$(dirname "$HERE")}/sessionizer.sh"
fail=0
check() { # NAME PROMPT QUERY WANTED
  local got
  got="$(FZF_PROMPT="$2" "$SCRIPT" --github-key "$3")"
  if grep -qF -- "$4" <<< "$got"; then echo "PASS: $1"
  else echo "FAIL: $1, got: $got"; fail=1; fi
}
# The prompt each press leaves behind, as fzf would pass it to the next.
prompt_after() {
  FZF_PROMPT="$1" "$SCRIPT" --github-key "$2" \
    | sed 's/^change-prompt(\([^)]*\)).*/\1/'
}

check "the first press lists your repos" "  " "" "--list-github"
check "a name typed earlier does not skip your repos" "  " x "--list-github"
mine="$(prompt_after '  ' '')"
check "a second press searches GitHub" "$mine" x "--search-github {q}"
check "with nothing typed it asks for a name" "$mine" "" "type a name"
check "and then searches" "$(prompt_after "$mine" '')" x "--search-github {q}"
exit "$fail"

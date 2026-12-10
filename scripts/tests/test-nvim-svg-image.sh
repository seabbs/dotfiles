#!/bin/bash
# shellcheck disable=SC2015  # pass and bad never fail
# Tests macOS ImageMagick SVG text font config and image.nvim remote badge setting.
# Usage: test-nvim-svg-image.sh [path-to-dotfiles-root]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${1:-$(cd "$HERE/../.." && pwd)}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/im-svg.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

fail=0
pass() { echo "PASS: $1"; }
bad() { echo "FAIL: $1"; fail=1; }

TYPE_XML="$ROOT/mac/ImageMagick-type.xml"
if [ -f "$TYPE_XML" ]; then
  pass "mac/ImageMagick-type.xml exists"
else
  bad "mac/ImageMagick-type.xml missing"
fi

if [ "$(uname -s)" = "Darwin" ] && command -v identify >/dev/null 2>&1; then
  mkdir -p "$WORK/home/.config/ImageMagick"
  [ -f "$TYPE_XML" ] && ln -sfn "$TYPE_XML" "$WORK/home/.config/ImageMagick/type.xml"

  cat > "$WORK/badge.svg" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" width="120" height="20">
  <g font-family="Verdana,Geneva,DejaVu Sans,sans-serif" font-size="11">
    <text x="10" y="14">docs | stable</text>
  </g>
  <text x="10" y="18">default font</text>
</svg>
EOF

  out="$(HOME="$WORK/home" identify -format "%wx%h" "$WORK/badge.svg" 2>&1)"
  if [ "$?" -eq 0 ] && [ "$out" = "120x20" ]; then
    pass "ImageMagick identify succeeds on SVG with text using type.xml"
  else
    bad "ImageMagick identify failed: $out"
  fi
fi

if grep -q 'mac/ImageMagick-type\.xml' "$ROOT/scripts/link.sh" &&
  grep -q '\.config/ImageMagick/type\.xml' "$ROOT/scripts/link.sh"; then
  pass "link.sh symlinks mac/ImageMagick-type.xml into ~/.config/ImageMagick/type.xml"
else
  bad "link.sh missing ImageMagick type.xml symlink"
fi

MOLTEN="$ROOT/nvim/lua/plugins/molten.lua"
if grep -q 'download_remote_images = false' "$MOLTEN" &&
  ! grep -q 'download_remote_images = true' "$MOLTEN"; then
  pass "molten.lua disables remote badge downloads in image.nvim"
else
  bad "molten.lua still has download_remote_images = true"
fi

echo
[ "$fail" = 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit "$fail"

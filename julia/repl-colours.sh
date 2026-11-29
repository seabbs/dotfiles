#!/bin/bash
# Write the StyledStrings faces file that colours the Julia REPL, from
# whatever colourscheme Neovim is actually using on this machine.
#
# This is a separate step from julia/setup.sh because it has to run after
# scripts/link.sh. nvim2juliarepl starts Neovim headlessly and asks it
# what each highlight group resolves to, so it needs ~/.config/nvim to
# exist; link.sh is what creates it. Run earlier, on a fresh machine, it
# would read an unconfigured Neovim's default colours and the guard below
# would then make that wrong file permanent.
#
# The file is machine state derived from the nvim config, not something
# to track in this repo, so it is written once and left alone. Rerun with
# --force after changing colourscheme.

FACES="$HOME/.julia/config/faces.toml"
APP="$HOME/.julia/bin/nvim2juliarepl"

[ -n "$1" ] && exec "$APP" "$@"

if ! command -v nvim >/dev/null 2>&1; then
  echo "nvim not found; skipping REPL colours"
  exit 0
fi
if [ ! -d "$HOME/.config/nvim" ]; then
  echo "~/.config/nvim missing; run scripts/link.sh first" >&2
  exit 0
fi
if [ ! -x "$APP" ]; then
  echo "nvim2juliarepl not installed; run julia/setup.sh first" >&2
  exit 0
fi
if [ -f "$FACES" ]; then
  echo "faces.toml already exists; rerun with --force to regenerate"
  exit 0
fi

# On a fresh machine this is the first headless nvim run, so lazy.nvim
# installs the plugin set first and it takes a while.
"$APP" || echo "nvim2juliarepl failed; run it by hand to colour the REPL"

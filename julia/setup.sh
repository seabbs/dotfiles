#!/bin/bash

# Install juliaup (manages Julia versions)
if ! command -v juliaup &>/dev/null; then
  curl -fsSL https://install.julialang.org | sh -s -- -y
fi

juliaup add release
juliaup default release

# Install global dev packages
julia julia/setup-packages.jl

# Install JuliaC as a standalone app in a temp env.
# Not in registry so must be dev'd from GitHub first.
# Installs the juliac binary to ~/.julia/bin.
#
# Usage:
#   juliac --output-exe myapp --bundle build --trim=safe --experimental .
#   juliac --output-lib mylib.dylib --trim=safe --experimental .
julia -e '
  using Pkg
  Pkg.activate(; temp=true)
  Pkg.develop(url="https://github.com/JuliaLang/JuliaC.jl")
  Pkg.Apps.add("JuliaC")
'

# Install Runic as a standalone app. Runic is the Julia formatter used
# across EpiAware (replacing JuliaFormatter); it has no style config and
# a single version to pin, so it lives outside the default environment.
# Pkg.Apps.add drops the `runic` binary into ~/.julia/bin, which is
# already on PATH (shell/.zshrc). Needs Julia 1.12+. conform.nvim picks
# it up for format-on-save (nvim/lua/plugins/formatters.lua). See #76.
julia -e 'using Pkg; Pkg.Apps.add("Runic")'

# Take the REPL's syntax colours from the Neovim colourscheme. 1.13
# highlights the REPL and reads its colours from a StyledStrings
# faces.toml; nvim2juliarepl starts Neovim headlessly, asks it what each
# highlight group actually resolves to, and writes that file. Not in the
# registry, so it is dev'd first, the same way JuliaC is above.
#
# Pinned to the release channel: the faces file only does anything on
# 1.13, and the default channel here may still be 1.12. Apps.develop
# rather than the develop-then-Apps.add dance JuliaC needs above, which
# fails for this one.
julia +release -e '
  using Pkg
  Pkg.Apps.develop(url="https://github.com/penelopeysm/NvimToREPLColor.jl")
'

# Generate the faces file once. It is machine state derived from the nvim
# config rather than something to track here, so it is left alone if it
# already exists. Rerun with --force after changing colourscheme.
if command -v nvim >/dev/null 2>&1 \
  && [ ! -f "$HOME/.julia/config/faces.toml" ]; then
  "$HOME/.julia/bin/nvim2juliarepl" \
    || echo "nvim2juliarepl failed; run it by hand to colour the REPL"
fi

# Add Julia env vars to zshrc (idempotent)
grep -qF 'JULIA_NUM_THREADS' ~/.zshrc \
  || echo 'export JULIA_NUM_THREADS=auto' >> ~/.zshrc
grep -qF 'JULIA_PROJECT' ~/.zshrc \
  || echo 'export JULIA_PROJECT=@.' >> ~/.zshrc

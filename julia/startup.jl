const REPL_PACKAGES = [
    :Revise, :JET, :Cthulhu,
    :CodeTracking, :PrettyPrinting,
    :BenchmarkTools, :TestEnv, :MuxDisplay,
    :TestItemRunner,
]

# Loaded in the background so the prompt (and Pkg mode) is usable
# immediately instead of blocking for the ~60-90s these packages can
# take to precompile their extensions on every fresh process.
#
# Ctrl+R is Julia's own history search since 1.13, which replaced the
# tv binding that used to live here. It takes mode prefixes: `=` exact,
# `!` exclude, `/` regex, `~` fuzzy, `` ` `` initialism, `shell>` to
# limit to one REPL mode, joined with `;`, and `?` for help.
# scripts/repl-history.sh still drives tv from the tmux popup, for the
# Julia, R and Python panes alike.
atreplinit() do _
    @async begin
        failed = Symbol[]
        for pkg in REPL_PACKAGES
            try
                @eval using $pkg
            catch
                push!(failed, pkg)
            end
        end
        # A juliaup bump moves the default environment (v1.12 -> v1.13)
        # and leaves every package behind in the old one. Say so once.
        # This used to be one @warn per package, which scrolled past
        # unread because the prompt is already drawn by this point.
        if !isempty(failed)
            printstyled(
                stdout,
                "\n", length(failed), " REPL package(s) not loaded: ",
                join(failed, ", "),
                "\nRun: julia ~/code/seabbs/dotfiles/julia/setup-packages.jl\n";
                color = :yellow,
            )
        end
        # MuxDisplay is loaded but not activated here: enabling it needs
        # a target pane, which only the editor knows. nvim's <leader>Ro
        # (nvim/lua/plugins/slime.lua) splits the pane and sends the
        # MuxDisplay.enable call with that pane id.
    end
end

# Shorthand for task and the global tasks in ~/code/seabbs/taskfiles.
#   t                  list this project's tasks, or the global ones if none
#   t test             run the project's test task (global task if no Taskfile)
#   tg                 list every global task
#   tg hpc:usage       same as task -g hpc:usage
#   hpc                the HPC overview
#   hpc usage          same as task -g hpc:usage (also hpc jobs, hpc timeline ...)
#   box disk DIR=~     same as task -g box:disk DIR=~
# Add -w to any of them to repeat it every 30 seconds on one screen.
# -w 10 or --watch=10 sets the seconds, WATCH=10 works too. Ctrl-C stops.
# For example: hpc usage -w   or   hpc queue -w 10
# In a project Taskfile, t keeps task's own -w (rerun on file changes).
# Tab completes task names after tg, hpc and box.

# _task_run <task command...>: run it, or repeat it when WATCH is among the args.
_task_run() {
  local -a args cmd
  local every= a
  cmd=()
  while [[ $1 != -- ]]; do cmd+=("$1"); shift; done
  shift
  while (( $# )); do
    a=$1; shift
    case $a in
      WATCH=*|--watch=*) every=${a#*=} ;;
      WATCH|--watch) every=30 ;;
      -w)
        if [[ -z $_TASK_NATIVE_W ]]; then
          every=30
          [[ $1 == <-> ]] && { every=$1; shift; }
        else
          args+=("$a")
        fi ;;
      *) args+=("$a") ;;
    esac
  done
  if [[ -z $every ]]; then
    "${cmd[@]}" "${args[@]}"
    return
  fi
  [[ $every == <-> && $every -gt 0 ]] || every=30
  local out
  while true; do
    out=$("${cmd[@]}" "${args[@]}" 2>&1)
    clear
    print -r -- "$out"
    print -P "\n%F{8}${cmd[*]} ${args[*]}  ·  every ${every}s  ·  Ctrl-C to stop%f"
    sleep "$every"
  done
}

# t runs this project's Taskfile when there is one (here or in a parent
# folder), otherwise the global tasks. t on its own lists them.
t() {
  local d=$PWD found=
  while [[ -n $d ]]; do
    [[ -f $d/Taskfile.yml || -f $d/Taskfile.yaml || -f $d/taskfile.yml ]] && { found=1; break; }
    d=${d%/*}
  done
  if [[ -n $found && $d != $HOME ]]; then
    if [[ $# -eq 0 ]]; then task --list; else _TASK_NATIVE_W=1 _task_run task -- "$@"; fi
  else
    if [[ $# -eq 0 ]]; then task -g --list; else _task_run task -g -- "$@"; fi
  fi
}

tg() {
  if [[ $# -eq 0 ]]; then task -g --list; else _task_run task -g -- "$@"; fi
}

# <area> [task] [VAR=value ...] -> task -g <area>[:task] ...
_task_area() {
  local area=$1; shift
  if [[ $# -eq 0 || $1 == *=* || $1 == WATCH || $1 == -w || $1 == --watch* ]]; then
    _task_run task -g -- "$area" "$@"
  else
    local name=$1; shift
    _task_run task -g -- "$area:$name" "$@"
  fi
}
hpc() { _task_area hpc "$@"; }
box() { _task_area box "$@"; }

if (( $+functions[compdef] )); then
  _task_area_names() {
    local -a names
    names=(${(f)"$(task -g --list-all --silent 2>/dev/null)"})
    names=(${(M)names:#${service}:*})
    _describe 'task' ${names#${service}:}
  }
  _task_all_names() {
    local -a names
    names=(${(f)"$(task -g --list-all --silent 2>/dev/null)"})
    _describe 'task' names
  }
  compdef _task_area_names hpc box
  compdef _task_all_names tg
fi

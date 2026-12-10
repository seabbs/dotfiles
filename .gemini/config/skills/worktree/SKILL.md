---
name: worktree
description: Create, list, or clean up git worktrees inside the current repository's worktrees/ subdirectory.
---

Manage git worktrees within the current repository.

- **Create**: `git worktree add ./worktrees/{branch} -b {branch}`
  Always create worktrees inside the current repository under `worktrees/`, validate creation, and report the path.
- **List**: Run `git worktree list` to show existing worktrees and branches.
- **Cleanup**: Check for uncommitted changes first, then remove merged worktrees with `git worktree remove worktrees/{branch}` and clean up the local branch if needed.

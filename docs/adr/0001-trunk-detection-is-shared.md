# 0001 — One definition of "trunk branch", shared by worktrees and sync

## Decision

`lib/git.sh` owns trunk-branch detection. The dotfile worktree helpers
(`linked/git_functions.sh`) and the repo sync (`sync/sync_repo.sh`) both source
it rather than deciding for themselves.

`GIT_TRUNK_BRANCHES` is ordered, not a set. `origin/HEAD` commonly points at
`main` even in a repo whose real integration branch is `develop`, so `develop`
is checked first and `origin/HEAD` is only a fallback.

## Why

The two sides answer the same question for opposite purposes: `git wt` needs to
know what a worktree may be cut from, and the sync needs to know which branches
it may fast-forward without asking. If they disagree, the sync can report a
branch as yours while `git wt` treats it as a trunk, or the reverse — a
disagreement that only shows up as the sync offering to delete real work.

Whatever the remote's default branch is counts as a trunk too, because that is
where a fresh clone lands. A branch is only "active work" if it sits outside
that set and holds commits the default has not seen.

## Consequences

Adding a trunk name means editing one array. Any new tool that needs the answer
sources `lib/git.sh`; it must not re-derive it from `origin/HEAD` alone.

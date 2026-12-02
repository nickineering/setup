# 0006 — The run re-execs itself when the update lands new commits

## Decision

`run.sh` sources `lib/*.sh` once at startup and sources each `steps/*.sh` as it
reaches it. Step 1 records `HEAD`, pulls, and `exec`s `run.sh` with the original
arguments when `HEAD` moved. The state snapshot taken before the pull crosses to
the new process in `SETUP_PRE_PULL_STATE`, so the `removed_*` diff survives the
restart.

## Why

The two halves of a run read the repo at different times: the libraries are in
memory from before the pull, the later steps come off disk after it. A commit
that changes a helper and its call sites together is therefore split in half
mid-run — old helper, new callers — and nothing about the mismatch is visible.
`set_difference` is the sharp case, because reversing its argument order leaves
it returning a well-formed answer to the opposite question: the run reports
every installed dependency as missing and every newly added package as removed,
then offers to uninstall real software.

Re-reading the libraries instead of re-execing would not be enough. `run.sh`
itself is the file most likely to gain the variable a new step file expects, and
a process cannot re-read its own script.

The snapshot has to outlive the restart because the second process sees the
pulled files only. Without it, the one run that pulls a state-file deletion is
the run that cannot detect it.

## Consequences

An updating run prints its banner and step 1 twice; that is the signal that the
restart happened.

Step 1 stays the only place that pulls. A second pull later in the run would
reintroduce the split with no restart to repair it.

A helper in `lib/` may be renamed or have its signature changed in the same
commit as its callers, with no two-stage release.

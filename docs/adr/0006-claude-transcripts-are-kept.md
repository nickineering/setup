# 0006 — Claude Code transcripts are kept, not pruned

## Decision

`linked/claude/settings.json` sets `cleanupPeriodDays: 3650`.

## Why

That setting is the retention period for session transcripts under
`~/.claude/projects/`, and it defaults to 30 days. Those transcripts are the
only thing `ccusage` reads — there is no second source — so under the default,
usage history silently stops existing a month after the fact.

This was found after the event: by 2 Dec 2026, 110 session transcripts from
October had been deleted, and `ccusage` was reporting $20 for a day with 97
prompts across 26 sessions because exactly one of those 26 files survived. The
survivors were accidental — sessions resumed late enough to refresh their mtime,
and subagent transcripts under `<session-id>/subagents/`, which the sweep
appears to miss. `~/.claude/history.jsonl` is not pruned and holds a session ID
per prompt, which is what made the loss measurable.

3650 rather than a rolling year because the point is an auditable spend trail,
and the growth is affordable: ~310 MB/month at current intensity.

## Consequences

Transcript growth is unbounded; `steps/05_cache_cleanup.sh` deliberately has no
tier for it, since pruning transcripts is the behaviour being disabled. Reclaim
by hand if it ever matters.

`ccusage` prices tokens at public API rates, so its figures are not the real
spend on Bedrock — AWS Cost Explorer is. Keeping the transcripts buys
per-session and per-project attribution, not an invoice.

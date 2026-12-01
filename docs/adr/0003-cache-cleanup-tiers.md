# 0003 — Caches are cleared, prompted for, or left alone

## Decision

`steps/05_cache_cleanup.sh` runs only under `--clean`, and sorts caches into
three tiers.

**Cleared without asking** — anything the tool re-fetches on demand: Homebrew
downloads, npm, uv's prune, Go's build cache, pip, Poetry, pre-commit's `gc`,
dprint, tldr, nvm's download cache, node-gyp headers, Copilot packages,
virtualenv, `gh`, and stale pyright versions.

**Prompted for individually, defaulting to no** — anything whose recovery costs
real time: stale Node toolchains, puppeteer browser revisions, Playwright
bundles, Cypress binaries, the whole uv cache, and pre-commit's built hook
environments. These are grouped at the end of the step so all the prompting
happens in one place, and declining every one of them is a valid outcome.

**Never touched**:

- `pypoetry/virtualenvs` — project environments, not cache
- browser and Electron profile caches (Chrome, Slack, Code, Postman) — they
  belong to running apps, and deleting them under a live process can take the
  profile with them
- `Docker.raw` — images and named volumes, not cache

## Why

A cleanup that silently costs a reinstall is worse than one that reclaims less.
The unprompted tier has already freed everything that costs nothing by the time
the first question is asked, so "no" to all of them still leaves the run useful.

Deletions go to the Trash rather than being unlinked, which means the bytes are
not actually free until the Trash is emptied. They are therefore tallied
separately and reported as pending rather than folded into the freed total.
Caches with a tool-native purge are emptied by the tool instead, so that space
does come back immediately.

## Consequences

A new cache needs a tier. The question to ask is what happens on the next use:
if the tool re-fetches, it goes in the unprompted list; if the tool errors until
someone runs a reinstall command, it needs a prompt naming that command.

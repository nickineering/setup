# 0004 — Self-hosted GitLab credentials route through `glab`

## Decision

For a self-hosted `GITLAB_HOST`, `configure/git.sh` sets

```
credential.https://<host>.helper = ""
credential.https://<host>.helper = "<glab> auth git-credential"
```

The empty value comes first. `gitlab.com` is skipped, and `linked/.gitconfig`
clears the global helper list the same way.

## Why

Homebrew's system gitconfig sets `osxkeychain` globally. Git runs credential
helpers in configured order and takes the first answer, so without a reset the
keychain answers first and keeps replaying the password it cached before the
token was rotated — authentication failures that survive rotating the token,
with nothing in git's output pointing at the keychain.

An empty helper value is git's documented idiom for resetting the list. It looks
like dead configuration, which is exactly why it needs stating: deleting that
line, in either file, brings the stale-credential behaviour back.

The reset is repeated in both `configure/git.sh` and `linked/.gitconfig` on
purpose, so the behaviour does not depend on the other one being present.

`gitlab.com` needs nothing: `glab` writes its own credential entry for whichever
host it logs in to, in the `!`-prefixed form. Both spellings are accepted when
checking whether the helper is already configured, so a run does not rewrite
what `glab` wrote.

## Consequences

A rotated token is picked up automatically, because every fetch asks `glab`,
which holds the live token.

`GITLAB_URL_ALIASES` is a separate concern handled by `insteadOf` rewriting in
the same file: an instance can answer on one hostname while reporting clone URLs
on another, and git rewrites before the credential lookup, so the rewritten host
is the one this helper is configured for. See the README's "GitLab Sync"
section.

# Architecture decision records

Decisions that are not obvious from the code, and that a future change should
have to argue with rather than rediscover. Code comments point here instead of
carrying the reasoning inline.

| ADR                                          | Decision                                                       |
| -------------------------------------------- | -------------------------------------------------------------- |
| [0001](0001-trunk-detection-is-shared.md)    | One definition of "trunk branch", shared by worktrees and sync |
| [0002](0002-narrow-homebrew-tap-trust.md)    | Homebrew taps are trusted before tapping, per formula          |
| [0003](0003-cache-cleanup-tiers.md)          | Caches are cleared, prompted for, or left alone                |
| [0004](0004-gitlab-credentials-via-glab.md)  | Self-hosted GitLab credentials route through `glab`            |
| [0005](0005-command-hook-covers-aws-only.md) | The Bash hook enforces AWS credential scoping and nothing else |
| [0006](0006-the-run-reexecs-after-a-pull.md) | The run re-execs itself when the update lands new commits      |

# 0005 — The Bash hook enforces AWS credential scoping and nothing else

## Decision

`linked/claude/hooks/validate-command.sh` checks two things and ignores
everything else:

1. An `aws --profile` that does not match the profile `claude-aws` granted is a
   hard block, not a prompt.
2. Whether an AWS call mutates is decided by its API action, and tiered here.

Only `aws` and `terraform` get PATH wrappers. `rm`, `git`, `ssh` and `dd` do
not.

## Why

Three layers already exist, and each is stronger than a regex over a command
string:

| Concern                           | Owner                                |
| --------------------------------- | ------------------------------------ |
| Filesystem and network boundaries | the sandbox, enforced by the kernel  |
| Destructive / outbound operations | `permissions.ask` rules, shell-aware |
| Judgement calls                   | the auto mode classifier             |

`permissions.ask` rules match inside `&&`, `||`, subshells and `$(...)`, which
pattern-matching on a command string does not. Pattern matching also produces
false positives: a read-only command blocked for containing a word.

The two AWS rules stay because no other layer can express them. A permission
rule matches on prefixes and cannot reach a positional word, so it cannot tell
`ec2 describe-instances` from `ec2 terminate-instances`. And a cross-account
`--profile` is not something approving would make correct, so it must block
rather than ask.

### Why not wrap the other four

- **`rm`** — covered by `Bash(rm *)`, by Claude Code's critical-path protection
  (which no allow rule overrides, and which catches `rm -rf "$VAR"/*`), and by
  the sandbox refusing the write. A location-gated wrapper on top refuses
  _after_ the user has approved, which only teaches people to route around it.
- **`git`** — a wrapper gate keys on something set at session launch, which is
  therefore present in every tool call. The gate is open at the top level and
  blind to the nested writes it would exist for; `git push` is a
  `permissions.ask` rule instead.
- **`ssh`** — unreachable. Plain ssh ignores the sandbox's proxy variables and
  cannot open a connection.
- **`dd`** — a `permissions.ask` rule.

## Consequences

The hook's parser has to be right about where a command starts, so it peels
leading whitespace, `VAR=value` assignments and exec wrappers, and splits on
command substitutions and subshells. A gap there is a way around the credential
boundary, which is what the negative controls in `tests/validate-command.bats`
pin.

Unrecognised AWS actions fail closed onto the approval prompt, so a new mutating
verb asks rather than passes.

---
description: Audit every comment and docstring in a codebase — delete noise and historical narrative, keep load-bearing warnings, move real architectural decisions to ADRs. Use when asked to review/clean up code comments, docstrings, or strip historical narrative from a reference doc.
argument-hint: '[path to scope, or "comments"/"docstrings"/"docs" to run one pass]'
---

## Calibrate before editing anything

1. Read `CLAUDE.md` / `CONTRIBUTING.md` for an explicit comment policy. It
   outranks everything below — "don't comment on past states" authorises the
   historical-narrative deletions, and the absence of any rule means be
   conservative.
2. Sample ~20 comments across 2-3 unrelated files. Where a codebase uses dense,
   deliberate "why" comments as its documentation strategy, applying the
   taxonomy literally would gut it.
3. Show the user two or three comments you intend to cut and confirm the
   keep-categories are in scope. Skip this and you get corrected mid-sweep.
   Treat the first correction as covering its whole class, and re-apply it to
   every file you already cut — not just the one they were looking at.

## Categories

| Category                                                     | Action                                                      |
| ------------------------------------------------------------ | ----------------------------------------------------------- |
| **Tautology** — restates the code                            | Delete                                                      |
| **Stale** — no longer true                                   | Delete, once proved                                         |
| **Historical narrative** — "used to be X, broke, so now Y"   | Delete, don't archive                                       |
| **Excuse** — justifies a hack                                | Fix the hack, then delete. Can't fix? Keep both and flag    |
| **Decision record** — cross-cutting architectural choice     | Move to an ADR; leave a pointer only if the line also warns |
| **Critical warning** — real, non-obvious breakage            | Keep: one line, present tense, no history                   |
| **Example usage**                                            | Keep the example, drop the prose                            |
| **Divider / phase label** — `# ── 3. Clone repo ──`          | **Keep**, even when it restates the next line               |
| **Provenance** — "sourced by X", "set in ~/.env.sh", credits | **Keep**, and verify it is accurate                         |
| **Orientation header** — prerequisites, env vars read        | **Keep**                                                    |

Deletion is the default for the first three only. For local rationale the usual
outcome is neither delete nor ADR but **shrink to one line and keep**.

## Add what's missing

Consistency cuts both ways, so the pass adds as well as deletes. Where a
keep-category comment sits on one member of a class of files and is absent from
a sibling — a secrets banner on three of four committed dotfiles, a provenance
line on every lib but one — add it rather than leave the odd one out. Match the
house format exactly, and assert only what you can verify: a banner claiming a
constraint that does not hold is worse than no banner.

The two mistakes to avoid:

- **Dividers and provenance are keeps.** They create a distinction, or an index,
  that no name can carry. In shell especially: there is no import graph, so the
  comment _is_ the list of callers.
- **"The README says it too" does not license deleting.** A file header
  repeating the README is wanted duplication — nobody editing line 200 is
  reading the README, and a required OS permission or env var belongs in front
  of them. Body-level retellings of a README section are still noise.

## Prove "stale" before deleting

One command each, and all three have been real:

- Named files (`# Sourced by configure/gpg.sh`) — grep the names.
- Enumerated call sites ("consumed by steps 4, 6, 7") — grep the symbol.
- A linter suppression — delete it, re-run the linter, diff. No change means it
  was dead. Keep every directive that still fires, justification text included;
  those are code.

## Excuses are bug reports

Check the claim — it is often false, or hiding a live defect. A `|| true`
excused as "may fail on a read-only dir" preceded an `ln -sfn` that then
clobbered the file whose backup had failed. "Can't use the shared helpers across
process boundaries" was simply wrong; `( ) &` inherits functions. When the fix
is an API change, do every call site and its tests in the same pass.

## In tests, a regression comment is the spec

It is the only record of why the test exists, so rewrite it as the present-tense
invariant and keep the failure mode rather than deleting it. A block explaining
why something is deliberately _not_ covered is a decision record — ADR it.

## Docstrings and prose docs: separate pass, different bar

Docstrings are expected to state purpose. Keep a present-tense sentence or two
plus an example if it helps; cut rationale essays, incidents and dates. A short
accurate one-liner stays as-is. A prerequisite the reader must act on stays even
if the README repeats it.

For a reference doc, same principle harder: describe only the present state, and
point at an existing ADR instead of re-narrating a decision. Grep for the doc's
filename first — a test may pin exact substrings from it.

## Protect loud warnings

Grep for `SAFETY-CRITICAL`, `WARNING:`, `MUST NOT`, `NEVER` and ALL-CAPS banners
before starting. The brevity bias will try to flatten them. Keep the severity
framing, any enumerated list of layers, and any cited past bug — in a warning
that bug is the failure mode, not idle history. Diff those files at the end and
restore anything diluted.

Projects often have their own marker for importance: `# !` on a boxed banner
headline, `!!!`, a leading `⚠`. Grep for it early, preserve it
character-for-character including the padding, and never normalise it into
ordinary prose — the marker is how a reader's eye finds the line, and it is also
your cue that the comment below it is load-bearing.

Never attribute to a person, here or in an ADR's rationale: write "the agreed
rule is...". Grep the names from `git log --format='%an' | sort -u` across the
whole repo, not only the files this pass touched.

## Mechanics

- **Use Edit, not `perl -i` / `sed -i`.** In-place editors rename over the
  original, which a sandbox can deny mid-edit; batch regexes also silently miss
  lines whose indentation you guessed wrong.
- **Deleting one trailing comment can reflow a whole aligned block.** Check with
  the formatter's diff mode (`shfmt -d`) on a copy; often replacing a junk
  comment beats removing it.
- **Restore byte-identically** via `git show HEAD:<file>`, then confirm with
  `git diff --quiet`. A retyped divider gets a different rule length and still
  reads as a change.

## Scale

Solo is fine: one session handles ~80 files and ~10k lines. Go directory by
directory, shared libraries first, running lint and tests after each so a
formatter interaction surfaces while the context is still narrow.

To parallelise, inventory comment _blocks_ per file (merge adjacent `#` lines —
`tokenize.COMMENT` fires per line; use `ast.get_docstring` for docstrings),
split into disjoint equal-sized file groups, dispatch one as a scope check, then
the rest as `subagent_type: "fork"` so they inherit the calibrated rules. Each
lints only its own files, runs no full suite, and leaves everything uncommitted.
Centrally afterwards: register ADRs in the doc index yourself (never in
parallel), run the full suite once, and re-point any test that pinned text you
moved. If a reviewer batch-rewrapped anything, check for mid-sentence cuts.

Watch for a turn-limited reviewer returning partial work (resume with
`SendMessage`, don't restart), alarm about "another group edited my files" —
normal sibling progress, verify with `git diff` and never let a subagent run a
wide `git checkout --` — and reports contradicting the working tree, where
`git diff` wins.

Expect unrelated defects; this is a close read of every file. Fix unambiguous
slips, flag anything needing a judgement call or a fact you would have to guess.

## Report

Files changed, line delta, ADRs created, what was protected, and anything left
for the user to decide.

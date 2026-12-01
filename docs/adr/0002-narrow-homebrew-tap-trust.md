# 0002 — Homebrew taps are trusted before tapping, per formula

## Decision

`steps/02_homebrew_taps.sh` grants trust to every desired tap _before_ running
`brew tap`, and narrows that trust to named formulae wherever
`state/brew_trusted_formulae.txt` lists entries for the tap. Trust is revoked
when a tap is dropped, and also when a `brew tap` fails.

## Why

`brew tap` parses every _trusted_ file in a tap at tap time and refuses the
whole tap if any one of them fails to load. A tap carrying an unrelated broken
cask therefore cannot be tapped at all while it is trusted wholesale — the
failure has nothing to do with the formula actually wanted.

Narrowing trust to the formulae in use leaves the rest of the tap untrusted and
unparsed, so a broken file elsewhere in it is irrelevant, while validation stays
on for everything that does get installed. Ordering is forced by Homebrew: trust
decides what tapping reads, so trust has to be in place first.

Revocation is read back from the trust store rather than from the state file,
because by the time a tap is being revoked the state file may no longer mention
it — a dropped tap leaves `brew_taps.txt` and `brew_trusted_formulae.txt` in the
same commit, and a tap that never landed can hold trust nothing explains.

## Consequences

A tap whose formulae are listed in `state/brew_trusted_formulae.txt` gets
formula-scoped trust; one that is not listed gets tap-wide trust. Pre-trust is
always taken back if the tap does not land, so a tap name that becomes real
later does not arrive already trusted.

A `brew` too old to have `brew trust` surfaces as a reported failure from
`run_trust`, not as an unexplained tap error.

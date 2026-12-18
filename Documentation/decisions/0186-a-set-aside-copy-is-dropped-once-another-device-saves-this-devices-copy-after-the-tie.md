# 0186. A set-aside copy is dropped once another device saves this device's copy after the tie

When two devices set each other's edits aside and one chooses the other's
copy, the other device still has two different texts and asks again.
On 2026-12-17 the owner decided that sync should drop the set-aside copy
when a strictly later save matches the live note or writing by the merge
comparison and the live copy still dates from the same second as the
set-aside copy.

## Considered options

- Keep the pair until someone answers here. We did this, and it asked
  the reader to settle the same disagreement twice.
- Drop the pair on any later arrival. This could discard the other
  device's text for good when this device's own edit comes back.

## Consequences

- A pair already stale when this rule arrived stays pending. The live
  copy has already advanced past the tie.
- A merge saved elsewhere that differs from both copies leaves the
  choice open here. So does an edit here since the tie, even if a later
  arrival matches that edit.
- A third device saving identical content again looks just like an
  answer. The saved copy carries no record of who chose it.

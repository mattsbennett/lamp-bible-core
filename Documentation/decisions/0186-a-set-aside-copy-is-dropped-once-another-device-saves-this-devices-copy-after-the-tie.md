# 0186. A set-aside copy is dropped once another device saves this device's copy after the tie

A tie is two different copies of one note or writing saved in the same
second; each device keeps its own copy live and sets the other's aside.
When one device chooses the other's
copy, the other device still has two different texts and asks again.
On 2026-12-17 the owner decided that a sync import (which includes
restoring a portable backup, but no other hand import) should drop the
set-aside copy when a strictly later save matches the live note or writing by the merge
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
- A third device saving content that compares equal again looks just
  like an answer. The saved copy carries no record of who chose it.
  That includes a device writing the old file format without pictures,
  whose copy compares by text alone, so a tie that differed only in
  pictures can be dropped this way.

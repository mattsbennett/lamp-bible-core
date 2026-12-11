# 0164. A copy the person chooses is dated as a save

When the person settles a disagreement between two copies of a writing, the
copy they keep must win on every device, so it is dated after both. Sync's
conflict choice, and an import's chosen conflict, did that with
`LampSyncMerge.resolutionTimestamp`: one second past the later of the two
copies and the clock. An import's restore of a deleted writing, and its undo,
did their own sums the same way. The ledger then recorded the choice at the
clock (the phone, and the import on both apps) or not at all (core's conflict
choice). A copy stored a second ahead of the clock, with its presence left
behind that second, is read by the ledger as saved at the end of its second,
so a deletion made on another device in the second after the choice lost to
it, and the writing came back.

Now each of these is dated by the stamp a save made here takes (`saveStamp`,
record 0162), with the other copy's second as one more floor: now, but in a
later second than both copies and any deletion, and recorded present at that
stamp. A choice between copies saved long ago is dated now, not a second
ahead. A conflict's choice goes through core's held save
(`LampPersonalLedgerStore.saveHeld`, `datedAfter`); the import computes the
stamp and its store records the copy present at the copy's own time, or now
if that is later, inside the write. The mark the import made at the end, at
the clock, now does nothing: made after a deletion on another device in the
meantime, it brought the writing back. A choice after a copy dated so late
that no stamp comes after it is refused and writes nothing, as before; an
import's is reported as failed, and an undo's leaves the writing.

## Considered options

- **Keep `resolutionTimestamp`, and record its time as the presence.** The
  ledger then compares the choice exactly, but the choice is still a second
  ahead of the clock, and a deletion by the clock on another device in that
  second still loses to it.
- **The save stamp** (chosen): one rule for every copy dated on this device,
  which the model already proves after both copies and the deletion.

## Consequences

- A note's conflict choice followed in core with record 0165's plan (item 2
  of `NotesHighlightsSaveStampPlan.md`); the phone's still uses
  `resolutionTimestamp` until that plan's item 4. A writing imported by hand
  through `importPersonalDevotional` was still recorded at the clock, in a
  write of its own, until the same item.
- A copy an import keeps with the file's own time (an update) is recorded at
  that time where it is ahead of the clock, so a file saved on a machine
  whose clock is fast is compared exactly too.

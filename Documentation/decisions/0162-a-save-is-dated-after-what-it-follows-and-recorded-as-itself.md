# 0162. A save is dated after what it follows, and recorded as itself

A writing's stored second decides sync's merge (`LampSyncMerge.decide`: a
later second wins, and different text at the same second is a conflict). Its
deletion ledger, in milliseconds, decides whether a copy outlives a deletion.
Both were taken from the clock independently. So an edit of a copy dated
ahead (another device's clock is fast) went in *older* than that copy, and
a device still holding the copy kept it at the merge. Two writers in one
second (an editor and a chat turn) shared a second, so a held save's check
missed the replacement.

Now a writing saved or deleted on a device is dated by one stamp, in
milliseconds (`LampPersonalSaveStamp`, `saveStamp` and `deletionStamp` in the
model). A save is stamped now, but in a later second than the stored copy
and the deletion it follows, and past that second's first millisecond, which
a deletion without an exact record takes. It is stored as the stamp's second, and the
ledger records its presence at the stamp itself. A deletion is stamped now,
but after the save it removes: after its recorded presence, and after the
end of the copy's second unless the ledger recorded that save exactly. Pushed
to the end of the second even then, it tied with an edit made after it on a
device still holding the copy, and a tie deletes (found in review). A copy
carried in by sync keeps its own second. A device's successive saves then
never tie, and the ledger compares each one exactly. A deletion outranks the
copy it removed whichever way the ledger reads it, and so does a deletion an
older app stamps by the clock alone.
Stamps run up to a few seconds ahead after a burst of saves, and settle once
saves are more than a second apart. The format is unchanged, so older apps
read the data as before. Record 0164 brings a writing's conflict choices and
restores to it, and record 0165 a note's saves and deletions; highlights
don't follow it yet.

## Consequences

- A burst of saves on one device (two in one second) runs its stamp a second
  or two ahead of the clock. An independent edit of the same copy on another
  device in those seconds then loses at the merge, though it came later.
  Saves this close apart are rare (the phone's autosaves are 5 s apart, the
  Mac's 1.5 s), and two independent edits that close have no meaningful order.
- A deletion's stamp is not a time on the clock, so whatever reads the ledger
  as one bounds it by its own: the Mac's sweep of a deleted writing's decks
  never dates a deck's tombstone later than the sweep.

## Considered options

- **The clock** (as before): ties and backwards dating, as above.
- **`max(now, base + 1)`, with presence still at the clock** (tried on the
  phone, 2026-12-10): a save stored a second ahead with its presence at the
  clock fell, in the ledger, to the reading that assumes the end of the
  second. A deletion made in between counted as before the save, and sync
  undid it.
- **`max(now, base)`** (tried on the phone, 2026-12-10): under a clock ahead
  elsewhere, every edit took the same second as the version it replaced, and
  `decide` called that a conflict.
- **A separate counter, or a (time, counter) revision**: orders saves without
  touching the clock's meaning, but needs a field older apps would drop when
  they write the data back.

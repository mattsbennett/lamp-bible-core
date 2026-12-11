# 0166. A set's own edit is dated after its copy; its ledger times stay on the clock

A highlight set's own edits (made, renamed, described) were dated by the
clock alone. A rename of a set synced from a device whose clock is fast
went in older than it, so that set's name won at the merge.

Now a set's own edit is stored in a later second than the stored copy and
any deletion of it (`saveStamp`, record 0162). Unlike a writing's or a
note's, the set's ledger times stay on the clock: its presence and its
deletion are recorded at the time of the act. The pass reads them as the
times of the set's module file, against tombstones the clock dates: a
set's deletion is queued for its file at the ledger's time
(`LampSyncHighlightModules.queuedDeletions`), and its file's save time is
now its ledger presence (`LampSyncSavedAt`), and its own second only where
the ledger has none, since that second can be another device's, or dated
ahead.

A highlight added to a set still moves its second to the clock on both
apps, so a rename after it on a set dated ahead is dated from there. A
weaker rule for those (never back, never past the clock) waits for the
phone, which moves the second by its own code and times the set's file by
that second: on the Mac alone, it let a set the Mac deleted come back from
the phone, and a later rename on the phone lose to the Mac's earlier one.

## Considered options

- **The clock.** The rename fault above.
- **The stamp for the set's presence and deletion too**, as a writing and a
  note have. Built first, and found in review to lose data: a deletion of a
  set dated ahead was queued for its file at a time in the future, so a
  different set published at the reused path meanwhile was tombstoned and
  reaped, and a new one made there was deleted before it was ever uploaded;
  and a set whose presence ran ahead outlived a deletion made by the clock
  on the phone.
- **Those stamps bounded by the clock** (`min(stamp, now)`, as the Mac's deck
  sweep does). The pass asks again from the ledger every time, so the bound
  creeps up to the stamp; and a save time capped at a pass's own now is
  still later than a deletion that pass weighs.
- **The never-back rule for highlights, on the Mac first.** The phone's
  faults above, until it follows.
- **The stamped second for the set's own edits, ledger times on the clock**
  (chosen).

## Consequences

- The ledger alone doesn't delete a copy of a set dated ahead: it reads it
  as saved at the end of its second. The set's deletion is carried by its
  file's tombstone; a device whose own ledger recorded a save of the set
  lets it go, since its file is timed by that save.
- A set dated ahead that no device's ledger recorded still outlives a
  deletion made by the clock until its second passes, as before. Letting a
  held copy that is exactly the deleted revision go, whatever its time, is
  the real fix, for every kind; it changes the modelled file plan, so it is
  a plan item of its own.
- Highlights and themes have no second, and are unchanged.

# 0169. A document arrival and a writer's conflict answer remain recoverable separately

A document can arrive while the writer is typing, and choosing the file can
leave the only copy of that typing on the discarded side of the answer.
The store gives incoming changes, conflict answers and recovered typing
distinct protected kinds. Each recorded event keeps both snapshots through
compaction, even when two events end at the same words.

## Considered options

- Suppressing the arrival loses the previous file or the downloaded version
  when the writer keeps their own words.
- Treating these changes as ordinary typing lets a run merge across them.
  A run that returns to its starting point can disappear from history.
- Manufacturing an agent edit mislabels the change and can make undo refuse
  a turn that never touched the document. Only an agent's work belongs to a turn.
- An optional flag on an existing kind leaves older compactors free to merge
  the snapshots away. An unfamiliar kind makes them skip the file intact.

## Consequences

The Mac reads all three kinds. On exit it files unsaved typing in history
as well as keeping an independent recovery copy. Recovered typing does
not establish the current file contents for a later save or duplicate
check. Recording incoming changes and conflict answers in the editor
follows with observation and turn attribution in 5d and conditional
saves in 5e.

A protected event has no agent turn. A retry with the same ID, kind,
document and snapshots returns the existing event. IDs covered by a
merge or known only from the retirement list cannot name a new event.

Two Macs can start counting independently. Each record takes the later of
its capture time and the latest ordering time in the folder. Ties use the
sequence and original event ID. A merge keeps its last event's position.
When overlapping merges end at the same event, their own IDs settle the
order. This preserves local order through clock reversals and gives both
Macs the same order after sync. Independent events with equal times or
skewed clocks have no provable chronology.

Keeping full snapshots costs space. Ordinary edits retain the tiered
compaction policy of 0015.

The new kinds land with their reader in one release, not reader first as
0015 asks of a format change. Revision history is read only by the Mac,
which has one user, the owner, who installs every build (2026-12-11);
an older Mac reading a synced history skips the unknown kinds and leaves
their files alone, and rolling back loses their entries from that
build's history, not the files.

# Notes and highlight sets: the save stamp

Status: items 1 (record 0165), 2, 3 (record 0166, without the contents
rule, which moved to item 5), 4 and 6 done; follow-up B in part (record
0167); follow-up A built and held back (see there). Item 5 waits for the
phone's data layer to move onto core. Follows
`WritingSaveStampPlan.md`, whose rule (records 0162 to 0164) this brings to
verse notes and highlight sets.

## Why

The two faults the writing plan fixed are still live for notes and
highlight sets, on both apps.

1. **Saves are dated by the clock alone.**
   - An edit of a note dated ahead (another device's clock is fast) is
     stored older than the copy it replaced. A device still holding that
     copy keeps it at the merge, and the edit is lost.
   - A rename of a set dated ahead loses the same way.
   - Two saves of a note in one second share a second, and different text
     at one second is a conflict to `decide`.
2. **Deletions are dated by the clock alone.** A note or set dated ahead,
   with no exact presence in the ledger, is read as saved at the end of its
   second. A deletion by the clock comes before that, so every other device
   keeps the copy and it comes back.
3. **A note's conflict choice still ships the first rejected rule.** It is
   dated a second past the clock by `resolutionTimestamp`, with its presence
   at the clock, so a deletion made on another device in that second loses.

## What is true today (origin, 2026-12-11)

### Notes: a row each, with its own second, merged by `decide`

- **Core and the Mac.**
  - `personal_notes` rows carry `last_modified`; the reader's note is
    `personal-notes:<verse>`, one per verse, and that id is its ledger key.
  - `saveVerseNote` (`LampLibrary.swift` ~4186) writes the caller's
    `lastModified` (default `Date()`, `LampLibraryModels.swift:1540`) and
    records presence at the clock.
  - `deleteVerseNote` (~4265) deletes the row, then records the deletion at
    the clock, never reading the row's second.
  - `resolveNoteConflict` dates the choice by `resolutionDate`
    (`resolutionTimestamp`, its only caller now) and saves through
    `saveVerseNote`.
  - The Mac's note editor saves through `setPersonalVerseNote`
    (`LibraryModel.swift:1486`). It holds no second and keeps no copy.
- **The phone.**
  - `note_entries` rows carry `last_modified`, merged by
    `LampSyncMerge.records` keyed by verse.
  - The notes panel dates each changed note by the clock
    (`ToolPanelView.swift` ~3720) and `saveChapterNotes` records presence at
    the clock. Deletions are recorded at the clock.
  - `resolveConflict` dates its three choices by `resolutionTimestamp` and
    saves through `saveNoteEntry`, so presence is at the clock.

So the stamp applies in full to a note's saves, deletions and conflict
choices. The held-save check does not: nothing holds a note by second.

### Highlight sets: a second three things move

- Core's `saveHighlightSet` dates a create or rename by the clock;
  `saveVerseHighlight` (~4669) sets the set's second to the clock on every
  highlight, even when the stored second is later; `deleteHighlightSet`
  records the deletion at the clock.
- Core's import gives the name to the strictly newer second; a tie keeps
  each device's own name, with no conflict.
- The phone's `renameHighlightSets` dates a rename `max(now, last + 1)` and
  records no presence; `updateHighlightSetModified` sets the clock after
  every highlight added, removed or moved, and can move the second back.
  The phone deletes a set by deleting its module and tombstoning the file.

### Highlights and themes: no second

`highlights` and `highlight_themes` rows have no modification time. They
merge as a union filtered by the ledger, compared in milliseconds through
`stampSet` and `stampCleared` already. Nothing here changes them.

## The rule, as it extends

- **A note** saved, deleted or chosen here is stamped as a writing is:
  `saveHeld(.nothing)` and `recordDeletion(…storedSecondStatement:…)`.
- **A set's own edit** (created, renamed, described) is a save and takes
  the same stamp.
- **A change to a set's contents** (a highlight added, removed or moved) is
  dated `max(now, start of the stored second)`, recorded present at it. It
  never moves the second back, so a later rename's floor is right, and never
  past the clock, so thirty highlights in a second don't run the set thirty
  seconds ahead. With no stored row it is a creation, and takes the save
  stamp.
- **A set's deletion** takes the deletion stamp.
- **A copy kept with its own time** by a hand import is recorded present at
  that time, or now if later (record 0164's rule).

## Items, in order

Items 1 to 3 stand whatever happens to the phone's data layer. Items 4 to 6
are the part a later convergence of the phone onto `LampLibrary` would redo.

### 1. Core: a note's saves and deletions take the stamp

- `saveVerseNote(_:preserveLastModified: Bool = false)`, returning the note
  as stored: by default through `saveHeld(db, .note, id, …, held: .nothing)`;
  with `preserveLastModified`, the note's own second, presence at
  `max(now, second × 1000)`.
- `setPersonalVerseNote` returns what the save returned; `deleteVerseNote`
  records the deletion with the row's second, before the row goes, in one
  write.
- `resolveNoteConflict` passes `preserveLastModified: true` until item 2.
- Lean: no new definition; prose in `SyncMerge.lean` and
  `Verification/README.md` says "a writing or a note". Coverage boundaries
  for `LampLibrary.swift` and `LampPersonalLedgerStore.swift` name notes.
- Tests, `LampNoteSaveStampTests.swift` (also in `Scripts/linux/tests.txt`):
  an edit of a note dated ahead is stored after it, and again a second
  later; presence is exact and a clock deletion after it deletes; deleting a
  carried note dated ahead deletes it on a second library, also through a
  blank `setPersonalVerseNote`; a save after a deletion is dated after it.
  Each fails with the old dating.
- No app source change; run the Mac's full suite before pushing.
- Record: new, "a note's edit is saved over whatever is stored" (no held
  check: a verse holds one note, so a refused edit has nowhere to go). 0162's
  last sentence amended.

### 2. Core: a note's conflict choice and hand imports

- `resolveNoteConflict` saves through `saveHeld` with `datedAfter` the later
  of both copies; `resolutionDate` goes.
- `mergeImportedNotes` records a hand-imported note present at its own
  second or now, in its write. `importPersonalDevotional(forSync: false)`
  does the same for writings (`LampLibrary.swift` ~3020, the path record
  0164 missed; the Mac calls it from `LibraryModel.swift:821`).
- Tests: a resolved note is dated now, not a second ahead, and a clock
  deletion after it deletes it; a hand-imported note or writing dated ahead
  is compared exactly.
- Record: 0164's first consequence amended (core's note choice follows; the
  phone's after item 4).
- Landed. Left from review: the "dated now" check on the choice is exact
  unless the clock turns a second during the call, when it only bounds the
  second; nothing here takes an injected clock (as in the writing plan's
  item 4).

### 3. Core: highlight sets

- `LampPersonalSaveStamp.contents(now:storedSecond:)` and a store function
  beside `saveHeld` for it. `saveHighlightSet` through `saveHeld(.nothing)`;
  `saveVerseHighlight` by the contents rule (the save stamp when it creates
  the set); `deleteHighlightSet` with the deletion stamp; a hand-imported set
  recorded at its own time or now.
- Lean: `contentsStamp`, its conformance table, and theorems that a
  contents change never dates the set back, is kept where recorded, and
  leaves a later rename dated after the copy.
- Tests, `LampHighlightSetStampTests.swift`: a rename of a set dated ahead is
  stored after it and wins at import; a highlight added leaves an ahead
  second where it was; thirty highlights leave it within a second of the
  clock; a rename after such a highlight is still after the ahead second;
  deleting a set dated ahead deletes it on a second library.
- Record: new, "a set's own edits are stamped as saves; a change to its
  highlights only keeps its second from going back". Considered: the full
  stamp for every highlight; the clock.
- **Revised in review (2026-12-11), twice.** As first built, the set's
  presence and deletion took the stamp too. The pass reads a set's ledger
  times as its module file's: a deletion queued at a future time tombstoned
  a different set published at the reused path, and a presence ahead
  outlived a deletion made by the clock. So the set's ledger times stay on
  the clock, and `LampSyncSavedAt` times a set's file by its ledger
  presence, by its second only where there is none. Bounding the stamps by
  the clock doesn't work: the pass asks the ledger again every time.
  Then the contents rule, on the Mac alone, let a set the Mac deleted come
  back from the phone (which still times the file by the set's second) and
  a later phone rename lose to the Mac's. So it moved to item 5, to land
  with the phone's. What landed: a set's own edit takes the save stamp for
  its second; highlights still move it to the clock. Record 0166.

### Follow-ups found in item 3's review (after extraction step 5)

- **A.** In the file plan, a held copy that is exactly the deleted revision
  and unchanged since goes, whatever its time says, on both apps and every
  kind. Precedent: a skill file has a save time only when its bytes differ
  from what was agreed (`WorkspaceSkillStore.skillFileSavedAt`). Changes the
  modelled `filePlanAction` and the exhaustive file-pass check.
  **Built and held back (2026-12-11), not landed.** The engine weighed a
  listed copy held as agreed without its save time (`weighedSaveTime`: its
  digest the one last uploaded or installed, nothing pending, from a
  revision a manifest recorded), leaving the plan and `filePlanAction`
  unchanged; the system model ran every sequence again with B's clock far
  ahead (an informed deletion of B's agreed copy then sticks, where without
  weighing 637 runs failed). Two review rounds showed the weak point is
  "a manifest recorded this exact revision", which this client's records
  can't establish: `pendingRevision == nil` isn't it (a pass that finds the
  server in step clears it without any bundle naming the revision); a
  `namedRevision` set on install and confirmation isn't either (a WebDAV
  listing can show a revision before its uploader's manifest names it; an
  in-step fetch with no ETag leaves old provenance on newer bytes; an upload
  is confirmed even where the closing manifest kept another revision; and
  the phone's `ModuleDatabase.libraryRecords` would drop the field between
  passes). The current manifest's last write as the evidence fails the other
  way: an older agreed copy after a newer write and its deletion keeps its
  time. Each gap loses an edit made after a deletion, while the fault A
  fixes only brings a deleted file back, so it waits for a shape whose
  evidence comes from the manifest a pass reads, not this client's records.
  The patch is kept outside the repos.
- **B.** Skip a ledger-queued set deletion when its path is held by a
  different set, or the listed revision isn't the one this client last had:
  closes the older hole of a replacement published before the Mac deleted,
  unseen by it.
  Landed in part (record 0167): `queuedDeletions` skips a path another
  existing set publishes. The second half, holding a set's queued deletion
  back while the server lists a copy this client never had, was built and
  taken out after review: the plan then took the server's file as a member,
  so an older copy of the deleted set it adopted outlived the deletion for
  good, and a pending upload on the folder provider, or a WebDAV GET without
  an ETag, kept the deletion waiting for ever. It needs another shape.

### 4. Phone: notes, after 1 and 2 are on origin

- `saveChapterNotes` writes each changed note through `saveHeld(.nothing)`,
  and records deletions with the row's second before the row goes.
- `saveNoteEntry` splits into a save made here (stamped) and a copy kept
  with its own time (the hand import). `deleteNoteEntry` and
  `resetPersonalModule` use the deletion stamp.
- `resolveConflict`'s three choices are saved with `datedAfter` both copies,
  as `saveDevotionalChoice` does for writings.
- Tests: a panel edit of a note dated ahead is stored after it; a note dated
  ahead and taken out is deleted by the ledger; each choice is dated after
  both copies and deleted by a clock deletion made after it.
- A small core commit updates the `ModuleDatabase.swift` coverage entry,
  pushed just before.
- The phone times a notes or writing module other than the collection by
  `max(last_modified)` of its rows (`LibrarySyncPass.swift` ~1689), so a
  note stamped ahead can keep such a module after it was deleted elsewhere:
  the keeping direction, as for any copy dated ahead; follow-up A is the fix.
- Landed. A note the Markdown import brings has no time of its own, so it
  is a save made here; one from a file that gives its time keeps it. Left
  from review: a custom notes module (not the collection) whose notes run
  ahead can outlive its deletion elsewhere, as above (follow-up A).

### 5. Phone: highlight sets (may wait for convergence)

`renameHighlightSets` and `saveHighlightSet` through core's save, with
ledger times on the clock as core's. With it, on both apps at once, item 3's
contents rule: `LampPersonalSaveStamp.contents` (never back, never past the
clock for a highlight; a save when it makes the set), `contentsStamp` in the
model with its table and theorems, `saveVerseHighlight` in core and
`updateHighlightSetModified` on the phone. Not before the phone's `savedAt`
reads its ledger presence rather than the set's second, as core's now does:
otherwise a set the Mac deleted comes back from the phone. Its faults are
mild: the Mac keeps the larger of its own second and the incoming one, so a
phone that moves its own second back doesn't lower the Mac's.

### 6. Core, after 4: drop `resolutionTimestamp`

Nothing calls it then: it goes with `resolvedRecordRevision`, its theorems,
conformance table and coverage entries, and the README's counts. Landed: the two theorems that a choice wins where it was made and on the
other device keep their names, restated over `saveStamp`; the Linux floor
drops by the two tests that went.

## Left as they are

- An edit over a newer synced note replaces it without a word, on both
  apps. The stamp makes that edit win everywhere, where before it won only
  on the device that made it.
- A highlight added on one device after a rename on another outvotes the
  rename, since one second serves both. A separate time for the name would
  be a format change.
- A tie on a set's second keeps each device's own name, with no conflict.
- A theme's name has no time: core's import always takes the incoming name;
  the phone only when the incoming set is newer.
- `deleteVerseNote` records a deletion when no row is stored, so a blank
  save of a note never stored here can delete another device's unsynced
  copy. The phone records only when a row was deleted.

## Fit with `CoreExtractionPlan.md`

- That plan keeps the stamp rules out as a new decision owned by their own
  plan, and the phone's data layer out as a separate, later track. This is
  that plan for notes and sets.
- Its step 5 (the pass into core) calls `LampLibrary`'s import and delete
  functions and does not edit them; the signatures it uses stay. Items 1
  and 2 touch only prose and rule lists in `coverage.json` and the README;
  item 3 and item 6 change counts, so whoever pushes second regenerates them
  (`check.sh --record`) rather than merging by hand.

## Records

- New with item 1 (no held check for notes) and item 3 (a set's two rules).
- Amended as each lands: 0162's last sentence, 0164's first consequence.
- Numbers: the next free on origin, checked again before pushing.

# A writing's save stamp: one rule for saves and deletions, in core

Status: done. Items 1 (record 0162), 2, 3 (record 0163), 4 (record 0164),
5 and 6 landed; item 6's fold was left, for the reason given there.

## Why

Two faults in how a writing's saves are dated and checked:

1. **The phone can bring back a deleted writing.**
   `ModuleDatabase.saveDevotionalEntry(_:ifNotNewerThan:)` (phone) refuses a
   newer stored row but writes over a missing one. It then records a presence
   that supersedes the deletion, so the writing syncs back to other devices.
   Core's `savePersonalDevotional(_:overCopySavedAt:)` already checks inside the
   write's transaction: `.notStored` when the row is missing, `.newer` when the
   stored second is later than the one held (`writePersonalDevotional`,
   `LampLibrary.swift`).
2. **Saves are dated by the clock alone, on both apps.**
   - An edit of a copy dated ahead (another device's clock is fast) is stored
     with an *older* second. A device still holding the ahead copy keeps it at
     merge and republishes it.
   - Two writers in one second share a second. A held-save check by second
     then misses the replacement, and different text at the same second is a
     conflict to `LampSyncMerge.decide`.

## Rejected on the phone, 2026-12-10 (iOS `efb78d7` review)

- **`max(now, base + 1)`, with presence still at the clock.** Two saves in one
  second put `last_modified` in the future while presence stays at the clock.
  `LampPersonalDeletionLedger.Entry.isDeleted` then falls to its "end of the
  second" branch, so a deletion in between counts as before the save and sync
  undoes it.
- **`max(now, base)`.** Under a clock ahead elsewhere, every edit takes the same
  second as the version it replaced, and `decide` calls that a conflict.

The fault in both was choosing the second without choosing presence to match.

## The rule

There is no new field and no format change. `last_modified` stays whole seconds
and the ledger stays milliseconds. What changes is how a device picks the two
numbers when it saves or deletes.

**A save made here** (not a copy carried in by sync), inside the write's
transaction:

- `floor` = the later of the stored row's `last_modified` and the second of the
  ledger's `deletedAt`, where either is known.
- `S = max(nowMs, (floor + 1) × 1000 + 1)`; with no floor, `S = nowMs`. The
  extra millisecond leaves the boundary itself to a deletion without an exact
  record, so an edit after such a deletion elsewhere outranks it rather than
  tying (found in item 1's review).
- The row is stored with `last_modified = S / 1000`, rounded down.
- The ledger gets `presentSince = max(presentSince, S)`.

**A deletion made here**, inside its transaction:

- `D = max(nowMs, presentSince + 1)`, and also at least
  `(storedSecond + 1) × 1000` unless `presentSince ≥ storedSecond × 1000` (the
  ledger recorded that save exactly). `storedSecond` is the deleted row's
  `last_modified`. Pushing D to the end of the second even after an exact
  presence tied it with an edit made after it on another device holding the
  copy, and a tie deletes (found in item 1's review).
- The ledger gets `deletedAt = max(deletedAt, D)`.

**A copy carried in by sync** (`preserveLastModified`) keeps its own second and
records no presence, as now.

What follows from the rule:

1. **No ties from a single device.** A save's second is later than the copy it
   follows and later than any deletion it follows. So `decide` sees a tie with
   different content only from two devices saving independently, or from an
   old app.
2. **Every save made this way is compared exactly.** `presentSince ≥
   last_modified × 1000`, so `isDeleted` takes its exact branch.
3. **A deletion always outranks the copy it removed**, in either branch,
   including a sync-carried or old-app copy dated ahead with no exact presence.
4. **"Stored second > held second" exactly means "replaced".** This holds once
   every local writer follows the rule, because sync replaces a row only for a
   strictly later second.

**Overflow:** a malformed `last_modified` near `Int.max` saturates and accepts a
tie, as `resolutionTimestamp` returns nil for the same case. The Lean model is
over `Nat`, so the coverage boundary says the clamp is Swift's.

**Settling:** stamps run up to a few seconds ahead after a burst of saves. They
fall back to the clock once saves are more than a second apart. The phone's
autosaves are at least 5 s apart; the Mac's wait 1.5 s.

### Worked cases

**Two saves in one second, at 100.200 s and 100.700 s**

- The first is stored as second 100, presence 100200.
- The second has floor 100, so S = 101000: second 101, presence 101000. No tie.
- An editor holding second 100 is refused as `.newer`.
- A deletion at 100.900 deletes, whether the new app makes it (D = 102000) or
  an old one does (D = 101001). The old-app case is the one the first rejected
  rule lost.

**Another device's clock 10 minutes ahead**

- The Mac saves at real time T; it is stored as T+600.
- The phone edits at T+60; it is stored as T+601. Today that would be T+60, and
  the second rejected rule gave T+600.
- T+601 beats T+600 on every device, with no tie.
- A phone deletion at T+80 has D ≥ presence + 1, so it deletes.

**A deletion between two saves**

- The Mac saves v1 and deletes it, while the phone still has v1 open.
- Sync removes the phone's row. The phone's queued save, made while the
  writing was still open, puts it back. It is dated after both the deletion and
  v1, so it survives as an edit made after a deletion, on old and new apps
  alike. Had the phone itself made the Delete, the save would write nothing.

**Old app and new app together**

- An old app reads new data unchanged: integer seconds and the same ledger.
- A new app reads old data unchanged. Where an old save has no exact presence,
  the row term in D covers it. No migration is needed.
- Two cases stay as they are:
  - An old app editing a copy dated ahead still dates its edit by its own clock
    and loses it at merge. That is today's behaviour under any clock skew.
  - Apps built before core `fb7fbf87` (2026-11-11) lack the exact branch, so
    they keep a copy deleted within its save's second. That errs toward keeping.

## The put-back choice (decided 2026-12-10)

The Mac puts a writing back when it was deleted **on another device** while the
editor still holds it, and says so (`LibraryModel.saveHeldWriting`; "decisions 8
and 9 of the always-edit plan"). A Delete on the Mac first closes the writing's
editors and waits for their way out. A save from work that outlived the editor
writes nothing. No record or plan document for those decisions was found.

**Decided by the owner:** the phone follows the Mac, so both apps share one
rule. A save puts the writing back when it was deleted on another device while
the phone held it open, and says so. Item 3 records this in a decision record.

Either way, the phone must refuse one case: its list's Delete
(`DevotionalPickerView.deleteDevotionals`) doesn't wait for an open writing's
save line. A queued save landing after a Delete on the same device must write
nothing.

## Items, in order

### 1. Core: the stamp rule, modelled, used by `LampLibrary`'s writing save and delete

**New files**

- `Sources/LampCore/LampPersonalSaveStamp.swift`: pure functions for a save's
  stamp and a deletion's stamp.
- `Sources/LampCore/LampPersonalLedgerStore.swift`: reads a ledger entry, and
  records a save or a deletion, over a GRDB `Database`. Public from the start,
  because the phone's `personal_sync_ledger` has the same columns.

**Changes to `LampLibrary.swift`**

- `writePersonalDevotional` reads the stored second and the ledger entry
  whenever it isn't preserving. It dates the row from the stamp and records
  presence at the stamp.
- Both forms of `deletePersonalDevotional` read the row's second before
  deleting.

**Lean (`Verification/SyncMerge.lean`)**

New definitions `saveStamp` and `deletionStamp`, with theorems that:

- a save's second is after the stored second and after the deletion's;
- a save's entry takes the exact branch of `tombstoneDeletesSecondsCopy` and is
  not deleted;
- a deletion stamp deletes the copy at the stored second, in both branches;
- a deletion stamped by today's `stampCleared` still deletes a new save (the
  old-app deleter);
- two successive saves never tie in `decide`, whatever `now` is.

Two conformance tables go with them, each with its `conform` block in
`SyncModelConformanceTests.swift`.

**`Verification/coverage.json`**

- A `sources` entry for each new file, in the same commit as the file.
- New rules on the `LampLibrary.swift` and `LampPersonalDeletionLedger.swift`
  entries.
- The ledger's boundary prose gains the stamp sentence.

**`Verification/README.md`:** the "Deletion ledgers" paragraph and the case
counts.

**Tests**, in `Tests/LampCoreTests/LampWritingSaveStampTests.swift`, with no
clock seam: a copy stored with `preserveLastModified` at now+600 stands in for
both clock skew and same-second saves. Each must fail when its fix is broken:

| Test | Fails when |
|---|---|
| An edit of a copy dated ahead is stored one second after it | the save is dated `now` again |
| A second edit is stored a second later again | same |
| Presence ≥ second × 1000, and a deletion recorded by today's `recordDeletion` gives `isDeleted == true` | presence is the clock (first rejected rule) |
| Deleting a sync-carried copy dated ahead deletes it, and a second library applying the ledger drops it | the row term is left out of D |
| A held save over second L, after another writer saved, is `.newer` | the two saves share a second |
| A save after a deletion is dated after it and beats the stale copy in `decide` | the deletion is left out of the floor |

**Apps:** no source change in either. Run the Mac's full suite against the
change before pushing, since its tests may pin `lastModified` to the clock.

**Record:** a new record, 0162 if that number is still free when pushing.

**Left as they are, from review:**

- A burst of saves runs a device's stamp a second or two ahead, so an
  independent edit on another device in those seconds loses at the merge
  (record 0162, Consequences).
- The Mac's deck sweep (`removeDecksOfDeletedWritings`) dates a deck's
  tombstone by its writing's ledger deletion. A deletion of a copy dated
  ahead is stamped after that copy's second, so the Mac now bounds the
  tombstone by the sweep's own clock (a Mac commit landing with item 1); a
  deck saved afterwards, even restored with its writing, stays. A deck edited
  on another Mac between the deletion and the sweep, within the skew of the
  device that dated the copy, can still go: the sweep has always compared
  clocks across Macs.
- The stamp tests read the clock as the library does, with a ten-minute
  margin for the copy dated ahead, rather than through a clock seam. A run
  suspended past that margin would fail; none of the stamp's rules depend on
  it.

### 2. Core: the held-save step over a `Database`

- One function taking:
  - the table name and the writing's id;
  - what is held, which is one of: a stored copy at a second; any copy or none
    (the Mac's put-back); or nothing;
  - `now`;
  - a closure that writes the row with the second it is given.
- It returns the second saved as, `.newer`, or `.notStored`.
- `writePersonalDevotional` goes through it, so there is one implementation.
- Tests: the existing `LampWritingSaveOverNewerTests`, unchanged, plus the same
  cases over a table shaped like the phone's `devotional_entries`. Each fails
  if the missing-row check or the newer check is removed.
- No Lean change: the check is `decide`'s order, already modelled.

### 3. Phone, after 1 and 2 are on origin

- `ModuleDatabase.saveDevotionalEntry(_:ifNotNewerThan:)` calls item 2's step
  inside `write`.
- `deleteDevotionalEntry` records the deletion with the row's second.
- For writings, `recordPersonalPresence` and `recordPersonalDeletion` call
  core's store, removing the phone's copy of the rule.
- `ModuleSyncManager.saveDevotional` stops taking `at:` and returns the second
  core chose.
- `DevotionalView` stops dating saves itself; `WritingSaveLine.stored` takes
  the returned second.
- `.notStored` puts the writing back, as the Mac does, when it was deleted on
  another device while open here, and says so. A save queued behind a Delete on
  this device, or from work that outlived the editor, writes nothing.
- Tests, extending `WritingConditionalSaveTests`:
  - a save over a missing row is refused and the ledger is unchanged (this
    fails today);
  - an edit of a copy dated ahead is stored after it;
  - two saves get different seconds;
  - deleting a copy dated ahead deletes it, by the ledger.
- A small core commit updates the `platformSources` entry for
  `ModuleDatabase.swift`, pushed just before the phone's commit.
- A decision record for the put-back choice.

**Left as they are, from item 3's review** (each a race the phone used to
lose outright; see the phone's commit for the cases): a Delete from a list
showing an older copy than sync removed; a "(your edits)" copy written, and
an editor left open, after a Delete in another iPad window; the put-back
notice under a full-screen deck or in the other window.

### 4. Core and phone: conflict choices and restores follow the rule

The first rejected rule's fault already ships here:

- `resolutionTimestamp` dates a chosen copy at least one second ahead of now.
- Core's `resolveDevotionalConflict` saves it with `preserveLastModified`, so it
  records no presence; the phone's records the clock.
- `LampWritingImportApply` dates a restored writing the same way.

Changes:

- Core's `resolveDevotionalConflict` records presence at or after the chosen
  second.
- `LampWritingImportApply` uses the core function instead of its own
  arithmetic.
- The phone's `resolveDevotionalConflict` and `keepAsCopy` go through core.
- Test: a resolved copy dated ahead, then deleted by today's deletion rule, is
  deleted. It fails when presence is left at the clock.
- The phone lands the same day as core.

Landed: a conflict's choice goes through `saveHeld` with the other copy's
second as `datedAfter`, on both apps. The import stamps its chosen
conflicts, restores and undos with `LampPersonalSaveStamp.save`, and both
stores record an imported copy present at its own time or now, whichever is
later, in the write; the end-of-import mark does nothing. `keepAsCopy`
already went through core with item 3. A note's conflict
choice still uses `resolutionTimestamp`.

Left, from review:

- **A stale choice.** If sync replaces a pending conflict's copy while its
  sheet is open, the choice still saves the copy it showed, now dated after
  the newer one. The cost is that the newer edit is replaced, as by any later
  save. This was already so before, with the choice dated further ahead, on
  both apps; checking the shown copies in the choice's transaction belongs
  with a reworked conflict sheet.
- **The clock in the tests.** The "dated now" checks are exact unless the
  clock turns a second during the call, when they only bound the second;
  nothing here takes an injected clock.

### 5. Phone only: one "(your edits)" copy per save line

- The Mac avoids a second copy by remembering the copy it wrote and saving over
  it with the held-save rule.
- The phone's `keepAsCopy` makes a new id every time. Keep the copy's id and
  second on `WritingSaveLine`, and write a second keep over the first with
  item 2's step.
- If a payload comparison is still wanted: block ids aren't stored
  (`DevotionalContentBlock`'s `CodingKeys` leave `id` out), and
  `ModuleSyncManager.sameDevotionalContent` already compares stored rows that
  way.
- Test: two keeps in one line leave one copy. It fails with the remembered id
  removed.

Landed (iOS `fa9e12e`): `WritingSaveLine` remembers the copy it kept, and a
later keep writes over it with `.copy(savedAt:)`; edited elsewhere or
deleted, it's left and a new copy is made, as on the Mac. Taking in the
newer version forgets it.

Left, from review:

- **Two copies after a race.** A save queued as the view goes, while a keep
  is reading the editor, is skipped only when the copy holds its very text.
  Otherwise it becomes a copy of its own: an editor's reply can come after
  typing it doesn't hold, so which is newer can't be told. Nothing is lost.
- **A picture in a refused copy's folder.** The copy is checked before any
  picture goes in, and a refused write takes back what it added, but a pass
  in the moment between can publish one: a duplicate of the person's own.
- **The tests share the app's database and media**, as the rest of
  `WritingConditionalSaveTests` does, with publishing turned off.

### 6. Optional, Mac

- Fold `saveHeldWriting`'s two library calls into one core transaction, using
  item 2's "any copy or none".
- Reword `LibraryModel`'s comment that describes a save stamped behind a copy
  dated ahead.

Landed: the comment (`absorbDevotional`) now says that was so when saves
were dated by the clock alone. **The fold is left.** `saveHeldWriting` makes
one call, one transaction, on every save but a put-back. Only after
`.notStored` does it ask `mayPutBack` and save again, and that second call
is itself checked and written in one transaction (`ifNotNewerThan`, a copy
or none). A newer copy landing between the two calls is refused by that
check. A deletion landing between them is put back by the second, stamped
after it: the put-back rule (record 0163), an edit written after a deletion
arrived wins, which one transaction gives a deletion arriving just before it
too. Folding them only moves that moment by the time between two calls. It
would need a core call that also says whether it put the writing back, which
nothing else wants.

Notes and highlight sets have the same shape. The core functions take a kind,
so they can follow later; they are not in this plan.

## Fit with `CoreExtractionPlan.md`

- Nothing there moves the phone's writing saves, `ModuleDatabase`, or the
  presence and deletion stamps. "The phone's own data layer" is under "What
  stays out". The phone reads through core functions over a GRDB `Database`,
  which is the seam items 2 and 3 use.
- **Its item 5** (the Mac's pass into core, including ledgers) moves code that
  reads the ledger. This plan changes how two stamps are chosen, not the
  ledger's shape. Landing item 1 first means item 5 moves the final code.
- **Its item 7** (`WritingReviewSession` for both apps) is the natural later
  home for a shared put-back rule.
- **This stays its own plan.** The extraction plan is moves, not new decisions,
  and item 1 here is a new decision. A line under "What stays out" there can
  say the writing save rule and stamps are this plan's.
- **Mechanical overlap:** `Verification/coverage.json`, the counts in
  `Verification/README.md`, and the table list in
  `SyncModelConformanceTests.swift`. Rebase onto whatever that plan has pushed.

## Records

- **New, with item 1:** a save is dated after the copy and the deletion it
  follows, and the ledger records it at that date. Its considered options:
  - the clock;
  - `max(now, base + 1)` with presence at the clock;
  - `max(now, base)`;
  - a separate counter, or a (time, counter) field. Rejected because it needs a
    format change that old apps would drop.
- **New, with item 3:** a save puts back a writing deleted on another device
  while it was open, on both apps (the Mac's rule, now the phone's too).
- **Agrees with** 0018 and 0019 (only an act deletes; `.notStored` writes
  nothing and infers nothing), 0002 and 0004. Nothing is superseded. Records
  0015 and 0016 concern the Mac's revision-history files, not `last_modified`,
  so the new rule is called a save's *stamp* to keep the two apart.

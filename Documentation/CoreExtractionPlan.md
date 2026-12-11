# Non-UI logic into core, before a third client

A Windows or Android app would start where the Mac does, on `LampLibrary`,
and would have to write again whatever the Mac keeps outside core. This plan
moves that logic into core, so a new client needs only its UI and thin
platform adapters (file pickers, the keychain, notifications, background
work). Asked for by the owner on 2026-12-10, after the portability plan
reached the items that wait for a real app.

## What stays out

- **The phone's own data layer.** Its combined module and user database, 60
  migrations and the Realm migrator are a storage topology, not a second set
  of decisions: it reads through core functions over a GRDB `Database`, and
  both apps run core's `LampSyncBundlePass` and `LampSyncEditableInstallChecks`.
  Converging it would replace about 17k lines and migrate real users' data
  one way, with sync records carried over so the first pass neither
  re-uploads nor deletes. That is a separate track, and cheaper after step 5,
  when the phone could take a core pass instead of keeping its own
  (owner, 2026-12-10).
- **The writing save rule and its stamps**, which `WritingSaveStampPlan.md`
  owns: a new decision, not a move. Item 5 moves code that reads the
  ledger, whose shape that plan keeps, so either may land first.
- **The Move** (`LibrarySyncController`'s archive-era migration). A new
  client has no archive-era library.
- **Renderers and views.** `LampPresentationUI` is SwiftUI, so a native
  Windows or Android UI can't draw a slide with it; that is a decision for
  the platform's own plan.

## Done

- **1. Which module each highlight set is published under** is core's
  `LampSyncHighlightModules`, in `LampCore`, and `setForModule` has a
  conformance table asking `setIDsByModule` every case.
- **2. The record of modules removed here and each collection's last save**
  are core's `LampSyncRemovedModules` and `LampSyncSavedAt`. Queuing tool
  output for removal stays on the Mac until item 7, beside the
  `WritingWorkspaceFiles` actor it runs on.
- **3. Sync settings** are core's `LampSyncBundleSettings` and
  `LampSyncSettingsCommit`, over `UserDefaults` as before: it keeps suites
  and whole domains on Linux as on Apple (2026-12-10, in the check's image),
  and core's own settings code already takes one, so an injected store would
  have bought nothing. What differs off Apple is equality: a Swift value is
  no `NSObject` there, so values are compared by `LampPropertyListEquality`,
  which the Mac's tests hold to `isEqual`. How a Windows or Android app keeps
  its preferences is that platform's plan.
- **4. The Mac's pass is its own value**, `LampSyncMacPass` in the Mac's
  support library: the gather, the engine's run and the settings, ledgers
  and records around it, taking what it read from the controller as inputs
  and handing back what it did. The controller keeps scheduling,
  credentials, status, probes, offloads and the Move.

## Order

Sync first: it is where a client writing its own version loses data, and a
decision that lives only in an app can't be held to the Lean model
(`Verification/README.md`).

| # | Item | Size | Test that fails without it | App change |
|---|---|---|---|---|
| 5 | The library's pass into core: local files, the pass library, local work, ledgers, deck sync and item 4's functions, over `LampLibrary`. Workspace files stay on the Mac as a participant (`plannedKinds` lets a client decline them, as the phone does) | L | `LampSyncEditableInstallChecks` for notes, highlights and writings, in core's own suite on Linux | Mac: the controller keeps credentials, scheduling, status and offloads |
| 6 | Reader value types out of `ReaderSupport.swift`: tabs and locations, parallel rows, citations, footnote marks, apparatus | M each | the Mac's tests, moved, on Linux | Mac: the hit tester stays |
| 7 | The writing workspace, then one `WritingReviewSession` for both apps; `LampWorkspaceSync` follows, closing item 5's participant | L | per piece | Mac and phone |
| 8 | When Windows is real: the agent runtime and the MCP handler, behind a process seam, probably a target of their own. Android needs the phone's remote-client logic in core instead | L | separate plans | — |

## Item 5's steps

Each lands in core and the Mac together, green alone. The detail, with
line numbers as of 2026-12-10, is the planner's report beside the plans
(`Personal Repos/lamp-core-extraction-item5-plan.md`).

1. Done: `LampFileModification` is `LampModuleKit`'s, and the Mac's pass
   library places pictures through core's `LampExclusivePlacement`.
2. Done: the deck ledger is core's `LampPresentationDeckSync`, which hands
   a client's prune in as `afterRemovingDecks`, and applying the bundle's
   ledgers to a `LampLibrary` is core's `LampSyncBundleLedgers`. The Mac
   keeps decks to and from a backup, and the prune.
3. Done: gathering what a `LampLibrary` holds is core's `LampSyncLocalFiles`
   extension, with `LampCommentaryMediaPlacement`, and the library's marks
   are core's `LampSyncLocalWork.marks(inLibraryAt:fileManager:)`. The Mac
   keeps its workspaces' gather and marks. Left as they are:
   - The reasons the moved gather gives for a picture left alone still say
     "this Mac"; a client off the Mac rewords them.
   - The library's marks are keyed to the byte, so two spellings of one
     name, which Linux holds as two files, are two keys. The Mac's
     workspace marks and the gathers' own lists still key by Swift string,
     which takes the two for one; APFS holds them as one name, and item 7
     moves the workspaces.
4. Done: the pass library is core's `LampSyncLibrarySide`, which takes
   a client's workspaces through `LampSyncPassParticipant` and its log
   through a closure. The Mac's participant is `LampSyncWorkspaceParticipant`;
   its gather half comes with step 5. Left as it is: a participant is
   told a kept copy's body before the copy is written, and if another
   writer takes the copy's freshly chosen name in that instant, the body it
   was told never lands. The editor's baseline for that copy is wrong until
   it reads the file again; nothing in Lamp races for those names.
5. The pass, with core's own install checks over a `LampLibrary` on Linux.

The Mac's workspace files and writing documents reach the pass through a
participant it hands in (`LampSyncPassParticipant`), which item 7 removes.
Without one, core's pass declines `.writingDocument` as it does
`.workspaceFile`, so a client without one syncs a writing's documents only
from item 7 (owner, 2026-12-10). The moved pass stays `@MainActor`, as the
Mac's is, and takes a logging closure, since core has no logger.

## Constraints

- **Coverage.** `Sources/LampCore/LampSync*.swift` is a coverage pattern: a
  moved file needs a `sources` entry in the same commit, and its
  `platformSources` entry goes, since an entry for a missing file fails.
- **The Lean model** changes only by new tables: these are moves, not new
  decisions.
- **One target.** Everything goes into `LampCore`, so the phone's project
  is untouched. `LampCore` is linked headlessly by `lamp-module` and the MCP
  server, so nothing importing a UI framework enters it.
- **Linux.** Each moved test passes on northtail or is listed in
  `Scripts/linux/apple-only-test-files.txt` with why; `check.sh --record`
  raises the floor.
- **Landing.** A type moved from the Mac to core lands in both repos at once:
  the same public name in two modules is ambiguous in between. Push core,
  then the Mac straight away.
- **Decision records.** Items 1 to 4 were reversible moves and didn't meet
  record 0153's bar. Item 5 may earn one paragraph, for workspace files as a
  participant, if that proves a real trade-off.
- **`Architecture.md`'s sync section** names types that no longer exist and
  leaves out the per-file pass; item 5 rewrites it.

## Not verified

- How large each of `LibraryModel`'s rules is, for an item after 7.

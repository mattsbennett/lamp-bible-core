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
  re-uploads nor deletes. That is a separate track, cheaper now that the
  phone could take core's `LampSyncLibraryPass` instead of keeping its own
  (owner, 2026-12-10).
- **The writing save rule and its stamps**, which `WritingSaveStampPlan.md`
  owns: a new decision, not a move.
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
- **4 and 5. The library's pass is core's.** `LampSyncLibraryPass` runs a
  pass over a `LampLibrary`: the gather (`LampSyncLocalFiles`,
  `LampCommentaryMediaPlacement`), the engine's run with
  `LampSyncLibrarySide`, and the settings, ledgers (`LampSyncBundleLedgers`,
  `LampPresentationDeckSync`) and records around it. `LampSyncLocalWork`
  says when there is work to start one. Core runs
  `LampSyncEditableInstallChecks` over it on a real library, on Linux too.
  A client's workspaces go through `LampSyncPassParticipant`, which item 7
  removes. Without one, a pass plans no workspace file and no writing's
  document, so a client without one syncs a writing's documents only from
  item 7 (owner, 2026-12-10). The pass stays `@MainActor`, as the Mac's
  was, and logs through a closure. The Mac hands in
  `LampSyncWorkspaceParticipant`, its log, the hold that keeps it from
  quitting while the records are written, and its deck prune; its
  controller keeps scheduling, credentials, status, probes, offloads and
  the Move. Left as they are:
  - The reasons the gather and the library side give for a picture or a
    document left alone still say "this Mac"; a client off the Mac rewords
    them.
  - The library's marks are keyed to the byte, so two spellings of one
    name, which Linux holds as two files, are two keys. The Mac's
    workspace marks and the gathers' own lists still key by Swift string,
    which takes the two for one; APFS holds them as one name, and item 7
    moves the workspaces.
  - The pass takes in and publishes the Mac's own settings plist
    (`macSettings`) from the defaults it is given, beside the shared
    preferences: `LampSyncBundleSettings` is the Mac's settings shape. A
    client off the Mac running it would write its defaults over the Mac's
    there; how that platform keeps its preferences, and whether it carries
    the plist at all, is decided in its plan before it runs this pass (as
    item 3 says).
  - A pass is run as the Mac's controller runs it: a fresh value each
    time, one at a time a library, each library with defaults of its own,
    and a settings journal recovered into the suite that left it. A second
    pass over a library stops before it begins, and each run stages in a
    folder of its own; beyond that, a caller that overlaps passes over two
    libraries sharing one defaults domain, opens a library through a link
    before its root exists, or changes suites between passes on one library
    gets what it asked for. Found by review, round 6, as one class: a
    caller doing what the Mac never does.
  - A participant is told a kept copy's body before the copy is written,
    and if another writer takes the copy's freshly chosen name in that
    instant, the body it was told never lands. The editor's baseline for
    that copy is wrong until it reads the file again; nothing in Lamp
    races for those names.

## Order

Sync first: it is where a client writing its own version loses data, and a
decision that lives only in an app can't be held to the Lean model
(`Verification/README.md`).

| # | Item | Size | Test that fails without it | App change |
|---|---|---|---|---|
| 6 | Reader value types out of `ReaderSupport.swift`: tabs and locations, parallel rows, citations, footnote marks, apparatus | M each | the Mac's tests, moved, on Linux | Mac: the hit tester stays |
| 7 | The writing workspace, then one `WritingReviewSession` for both apps; `LampWorkspaceSync` follows, closing item 5's participant | L | per piece | Mac and phone |
| 8 | When Windows is real: the agent runtime and the MCP handler, behind a process seam, probably a target of their own. Android needs the phone's remote-client logic in core instead | L | separate plans | — |

## Item 6's steps

Each lands in core and the Mac together, green alone. The Mac keeps its
names as typealiases in `ReaderSupport.swift`, so its call sites don't
change. The detail, with line numbers as of 2026-12-11, is the planner's
report beside the plans (`Personal Repos/lamp-core-extraction-item6-plan.md`).
Nothing that takes `NSAttributedString`, `NSParagraphStyle`, `NSFont` or
`CGFloat` moves; the hit tester and the marks drawn into text stay.

1. Done: citations and parallel rows are core's
   `LampReaderCitationFormatter` and `LampReaderParallelRows`.
2. Done: a reader's place and tabs are core's `LampReaderTabs.swift`
   (`LampReaderLocation`, `LampReaderTab`, `LampReaderTabCollection`,
   `LampReaderTabSessionStore`), kept in whatever `UserDefaults` the app
   names; the Mac's suite of its own is its `ReaderTabSessionStore.store`.
3. Done: a verse's layout and markers are core's `LampReaderVerseLayout.swift`
   (`LampReaderVerseLayout`, `LampVerseOffsetUnits`, the `LampVerseOffsets`
   extension, `LampReaderFootnoteMarks`' placement, `LampReaderNoteLink`,
   `LampReaderOpenedNote`, `LampReaderPoetryLayout`). What draws them into
   AppKit text (the layout's paragraph styles and `draw`, the marks'
   `label` and `insert`) stays on the Mac as extensions of the core types.
   The decision records that name `ReaderSupport.swift` (0098, 0101, 0107,
   0118) are history and keep their wording.
4. The apparatus loader, with `CommentaryModuleRevision`'s value.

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
- **Decision records.** Items 1 to 5 were reversible moves and didn't meet
  record 0153's bar; the participant is internal, has one conformer, and
  item 7 removes it.

## Not verified

- How large each of `LibraryModel`'s rules is, for an item after 7.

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
  The pass gathers and plans a writing's documents even when
  `syncsWorkspaceFiles` is off. Decks and their assets sync by default.
  With `syncsDecks` off, the pass skips their files and revision requests
  but keeps listed paths for tombstone pruning. It resolves all merged
  versions. If any version adds a deck deletion or advances its stamp,
  the pass joins those deletions into the current ledger. Otherwise it
  keeps the ledger byte for byte, leaving it absent if it was absent.
  The client supplies `here` for reasons a file was left alone, separately
  from the device name on kept copies. The `settings` input defaults to
  `.macDefaults`, which recovers the Mac's journal and syncs `macSettings`
  and shared preferences through the supplied defaults. With `.client(part)`
  the client handles its own settings and shared preferences. It receives
  the snapshot before the gather, computes its contribution
  on each write attempt and records the result once the update succeeds.
  The pass runs only from one bundle. Conflict versions of it are merged
  first, in a write of their own. With `.macDefaults` the run then goes on
  to the pass. With `.client` the part receives the snapshot and its
  versions, contributes and commits for that write, and the run ends with
  `PassError.mergingCopies`; the next run, with a new part, is the pass. The
  client prepares again when the merged bundle or its versions differ from
  those it received. A version that comes during the pass ends it with no
  bundle written. An unreadable ledger that differs between the copies, a
  name they spell two ways (unless it is a file both record the same deletion
  of), or with `.macDefaults` different `userSettings`, stops the run with no
  bundle written. With decks off, the merge leaves out
  the versions' deck deletions and joins them after the check, so the merge
  itself changes the current ledger's bytes only where one advances it. A
  client's part can still write the ledger again as it contributes.
  The pass stays `@MainActor` and logs through a closure. The Mac hands in
  its workspace setting, its log, the hold that keeps it from quitting
  while the records are written, and its deck prune. Its controller keeps
  scheduling, credentials, status, probes, offloads and the Move. Left as
  they are:
  - The library's marks are keyed to the byte, so two spellings of one
    name, which Linux holds as two files, are two keys. The Mac's
    workspace marks and the gathers' own lists still key by Swift string,
    which takes the two for one; APFS holds them as one name, and item 7
    moves the workspaces.
  - The Mac's controller runs a fresh pass each time, one at a time per
    library. Each library has its own defaults, and `.macDefaults`
    recovers a settings journal into the suite that left it. A second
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

- **6. The reader's value types** are core's: citations and side-by-side
  rows (`LampReaderCitationFormatter`, `LampReaderParallelRows`), a reader's
  place and tabs (`LampReaderTabs.swift`), a verse's layout and markers
  (`LampReaderVerseLayout.swift`), and what a translation prints beside its
  verses (`LampReaderApparatus.swift`, with `LampModuleRevision`). The Mac
  keeps its names as typealiases, so its call sites didn't change, and
  keeps what is AppKit's: the hit tester, the marks drawn into text, the
  layout's paragraph styles and drawing, the markers' labels, where its
  windows' tabs are kept (`ReaderTabSessionStore.store`) and how it reads a
  module file's revision (`init?(fileAt:)`). The phone has its own copies
  of some of these (`StrongsParser.swift`, `ReaderMarkers.swift`,
  `ReaderNoteSheet.swift`), not yet replaced. Left as it is: the apparatus
  and the verse text it is drawn beside are two reads of the library, and
  the revision is the caller's, read before them; a translation installed
  again between them can pair one edition's markers with the other's text
  until the next read. Closing it needs both read in one snapshot of the
  library, with the revision. The decision records that
  name `ReaderSupport.swift` (0098, 0101, 0107, 0112, 0118) are history and
  keep their wording.

## Order

Sync first: it is where a client writing its own version loses data, and a
decision that lives only in an app can't be held to the Lean model
(`Verification/README.md`).

| # | Item | Size | Test that fails without it | App change |
|---|---|---|---|---|
| 7 | The writing workspace, then one `WritingReviewSession` for both apps; `LampWorkspaceSync` follows, closing item 5's participant | L | per piece | Mac and phone |
| 8 | When Windows is real: the agent runtime and the MCP handler, behind a process seam, probably a target of their own. Android needs the phone's remote-client logic in core instead | L | separate plans | — |

## Item 7's steps

Two tracks that don't depend on each other. The detail, with line numbers
as of 2026-12-11, is the planner's report beside the plans
(`Personal Repos/lamp-core-extraction-item7-plan.md`).

**The workspace (core and the Mac).** Each step lands in both, green alone;
the Mac keeps its names as typealiases. Each makes some of
`LampSyncPassParticipant`'s requirements core's own, and the last deletes it:
the device's name and whether this Mac syncs workspace files (0024) become
values handed to the pass.

1. Done: the workspaces' owner is core's `LampWritingWorkspaceFiles` (the
   Mac's `WritingWorkspaceFiles` is its name for it), where a workspace is
   is core's `LampWritingWorkspace`, and queuing tool output for removal is
   core's `LampSyncRemovedModules.queueToolOutput`.
2. Done: a writing's revision history is core's
   `LampDevotionalAgentRevisionStore.swift` (the store, its records and
   compaction); the Mac's names are typealiases of it.
3. Done: chat transcripts' format, store and merge, their file names and
   `LampInstallIdentity` are core's `LampAgentChatTranscriptStore.swift`;
   the chat queue, continuation and run summaries stay the Mac's runtime.
4. Done: Lamp's skills' table and the reader's choices are LampModuleKit's
   (`LampBundledSkills.swift`, which the settings codec's keys now come
   from), and a workspace's skills are core's `LampWorkspaceSkillStore`, with
   `LampWorkspaceFile` for bounded reads; the bundled catalog's files stay
   the Mac's. A pass deletes a skill's file and reads its save time itself. Left as it
   is: a skill's file names are published in NFC and saved as Swift strings,
   so on a volume that keeps two spellings of one name (Linux), a deletion
   from elsewhere of a decomposed name, or a save of both spellings at once,
   reaches only one. Only a file named by hand off Apple has such a name;
   the tree a skill is copied by is keyed to the byte.
5. Done: the workspace file ledger (`LampSyncWorkspaceFileLedger.swift`),
   its source and offload queries (`LampWorkspaceSources`) and a workspace's
   documents on disk (`LampWorkspaceTextFileStore`) are core's; a pass asks
   them itself whether the last sync held a document, notes it synced, and
   reads offloads, sources and revisions held without a file. The Mac's
   `LampWorkspaceSync` keeps the exporter and importer. Ledger keys are
   still Swift strings, so two spellings of one name share a key (as the
   marks, item 5). A slash (U+002F) separates workspace path parts by
   Unicode scalar, even when the next part starts with a combining mark.
   Such names are accepted at creation and sync like any other valid name.
   The ledger keeps its original normalization of stored document keys to
   preserve their bytes.
   **Before step 6: a sync-concurrency pass**, planned first (owner,
   2026-12-11; the plan is `lamp-sync-concurrency-and-names-plan.md` beside
   the repos). Its items 1-3 are done: the server lock counts every
   outstanding offload, workspace paths have one rule (record 0168), and
   names starting with a combining mark sync again. Left from their
   reviews, each rare and erring toward keeping a lock or holding a file
   back, never losing one:
   - On a volume that keeps both spellings (Linux), an offload recorded in
     one spelling is not cleared by a readable copy in the other, so the
     copy stays held back and the lock stays.
   - A workspace folder with the hidden flag but an ordinary name counts
     toward the lock, but Download All and the server's tombstones don't
     reach its acts, so only unhiding it lifts the lock.
   - A library whose lock was lost, with a marked offload, that has since
     switched to folder sync recovers the lock against the folder, not the
     WebDAV server the offload went to.
   - An unreadable source whose case differs from its act's key on a
     case-insensitive volume still stops consolidation, so the writing's
     workspace doesn't open until access is restored.
   - The disabled Remove button on a blocked source says to download it,
     where the row says to restore access.
   Items 4-9, the races below and the source times, are next:
   - A source replaced between passes, with no inventory between, keeps
     its old attachment time; with an unreadable ledger a gathered source
     has none. Either way another device's tombstone can delete the
     replacement though its digest differs from the last agreed copy.
   - A source deleted, then attached again with its old modification date
     before the workspace's first sync, still reads as deleted, and the
     importer can remove it.
   - The editor compares the disk text and saves (`writeOpened`, under the
     document store's per-file lock) as two steps: an intake between them
     is overwritten, and the next pass can publish the stale text.
   - A document's trash compares and moves on the workspace actor, outside
     that lock, so an editor save between them is trashed; import undo
     leans on the same comparison.
   - A new document is created outside the lock, so an intake that found
     it absent can replace it without a kept copy.
6. Done: a workspace's sources (`LampWorkspaceContextFileStore`: attaching,
   removing, consolidating, pruning shared objects, verified unlink,
   offloading) and the offload model (`LampWorkspaceSourceOffload`: the
   sweep, rows, verification, the server's observations and the lock) are
   core's. Offloading refuses volumes off Apple (0159) and its tests are
   Apple's. A pass removes a source for the manifest itself, so the
   participant loses that requirement; the Mac keeps the controller's
   scheduling, the editor's state and the exporter and importer.

   **Sources-store hardening, a backlog of its own.** W6's third review found
   behaviour the Mac's code already had, moved unchanged:
   - Consolidation renames a shared object over a standalone source without
     rechecking the source it hashed, so a concurrent outside edit is lost.
   - Attachment reuses an object by data alone, so a file with a different
     resource fork gets the first one's fork.
   - Off Apple, consolidation can drop extended attributes it can't know
     (0159); on Apple it can drop a differing quarantine mark.
   - Consolidating a source with a pending offload request withdraws the
     request, and a failed automatic offload forgets one.
   - The duplicate search considers hidden files, and one unreadable
     candidate stops an unrelated attachment.
   - Live context files are hashed through a mapping, which a truncation can
     turn into a crash.
   - An offload batch ignores cancellation.
   - A server file that's missing is charged to the read budget.
7. Done: the workspace exporter and importer, the gather's workspace half
   and local work (`LampWorkspaceSync`), and the publications an editor
   observes (`LampWorkspaceDocumentsTakenIn`) are core's.
   `LampSyncPassParticipant` is gone: the pass takes the device name and
   whether workspace files sync as values, resolves the workspace root
   itself, and calls core's exporter and importer. The phone, which
   implements `LampSyncPassLibrary`, never used it.

   **Workspace import hardening, with the sources store's backlog.** W7's
   review found behaviour the Mac's code already had, moved unchanged:
   - Preparing a workspace on its first sync writes an empty skill
     selection, which then outranks the incoming one.
   - A custom skill or selection edited during a pass can be overwritten by
     its download, since the gather hashed a snapshot.
   - An incoming selection is written before it is validated, so a bad one
     blocks later imports.
   - A catalog-only import doesn't refresh enabled workspaces.
   - The skill importer uses the standard defaults, not the pass's.
   - Off Apple, a decomposed document name is published in NFC and then
     missed at intake and removal.
   - The documents-only work poll still enumerates context files.

**The review (core and both apps).** Both apps use the shared work line
and session engine; the phone took them in its own track (P7, P8). Each app
keeps its own record of restores owed: the Mac on disk, the phone in memory
until the owner says otherwise. A notice that the marks may have changed
(`checkNow()`) only ends the poll's wait; the poll's own look stays the
only reader.

1. Done: the work line and a save's carry (`LampWritingReviewWork`) are
   core's. What holds the app open while work waits is the caller's (the
   Mac counts pending writes; the phone will take a background task), and
   so is the check that a save is still what's stored (the Mac compares
   the Markdown; the phone, the revision). Each library keeps its own save
   generations (`Saves`), and a carry can say whether it wrote. A late
   fill reports that it was dropped.

   **Work line hardening, with the backlogs above.** R1's review found
   behaviour the Mac's code already had, moved unchanged:
   - An edit, then a details-only save, both before either carry runs:
     the first carry is overtaken and the second has no text the marks
     were anchored in, so they're stranded.
   - Save generations are keyed by `String`, so two writings whose IDs
     differ only in normalization share a counter.
   - A fill can be accepted just as the place times out, and then report
     true for work that's dropped.
   - A carry checks the marks file exists before its stored check awaits,
     so a sync deleting the file meanwhile has it written back empty. The
     same early check means a first marks file that sync downloads during
     the stored check isn't carried by that save; the next save takes it
     (found by the phone at P7). Fix the two together.
   - A carry's generations are held weakly, so a library released with
     carries queued lets an overtaken one run.
   - A prose write with no document isn't in the line, so `drained()`
     doesn't wait for it.
2. Done. `LampWritingReviewSession` follows one editor, plans and records
   restores, and keeps reads and draws clear of that session's writes.
   The Mac adapter keeps Observation, page identity, warnings, agent notes
   and the queue for restores owed.

   **Session hardening, with the backlogs above.** R2's review found
   behaviour the Mac's session already had, moved unchanged:
   - Two prose clears can land in one order and be taken up in the other,
     so the first's record, taken up last, draws a mark the second
     cleared, until a later read.
   - A file with no marks is followed under the writing's own key, so a
     restore owed in the prose, recorded while that file is open, fails
     rather than going to the prose's file, and a late refusal or stale
     report then remembers that file's text under the prose key, where it
     becomes a carry source when the writing is reopened.
   - Places compare by `String`, so after switching between two writings
     whose IDs differ only in normalization, a late restore for the first
     is recorded in the second.
   - The write exclusion is per session: another window's writes, and
     records made for another place, are outside it.
   - A same-place follow relies on cancellation, with no generation of its
     own, and a sending draw can take a resend asked for while it ran.
   - A failed clear can already have marked a restore owed as cleared.

Both apps follow the Mac's rules: the owner's choices, the first three on
2026-12-11 and the rest on 2026-12-12, with a ✓ answered in the text the
engine holds. Prose clears
run independently and document clears keep their place before renames.
Clears carry from the editor's own texts and reach over block syntax.
Any applicable clear suppresses fresh marks for a restore already owed.
A page restore can fall back to the editor's spelling. A draw that sends
marks can satisfy a resend requested while it was running.

Stays out of item 7: the agent runtime and what prepares a workspace for an
agent (item 8), the chat panes and both editors' bridges, and the Mac
editor's document model and the phone's Files sheet, which are a refactor of
a view rather than a move.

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
- **Decision records.** Items 1 to 6 were reversible moves and didn't meet
  record 0153's bar; the participant is internal, has one conformer, and
  item 7 removes it.

## Not verified

- How large each of `LibraryModel`'s rules is, for an item after 7.

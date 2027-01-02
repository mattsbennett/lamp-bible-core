# Sync design B: core API

Status, 20 October 2026: batch 1 is implemented in core and uncommitted. That
covers the layout, the manifest, the file plan, the settings bundle and store,
and conditional delete. Batch 2 is the folder store and the Mac's migration,
which are still proposals below. Comments go to `lamp-bible-macos-d8`, which
owns core.

Design B, as the user chose it on 18 October:

- Each module is its own file, and those files are the truth.
- The archive shrinks to a small settings bundle that also lists the library's
  members.
- Only the Mac migrates.

Step 1 (streaming reads and writes, below) keeps the archive affordable until B
replaces it.

## The layout on the server

| What | Path | Bytes |
|---|---|---|
| Settings bundle | `lamp-bible.lampsync` | format 4 (see below) |
| A module | `<Kind>/<id>.lamp`, e.g. `Translations/kjv.lamp` | as the phone writes them today |
| A personal module | `Notes/…`, `Highlights/…`, `Writing/…` | as the phone writes them: `LampWebDAVPersonalArchiveAdapter` output, with module IDs rewritten |
| Writing media | `WritingMedia/<module>/<writing>/<file>` | the media file |
| Book images | `BookMedia/<module>/<path>` | the image, as the phone uploads it today |
| Lexicon media | `DictionaryMedia/<module>/<file>`, both names plain ASCII | a picture or recording named by one or more articles |
| Commentary media | `CommentaryMedia/<module>/<file>`, the module and the file each one plain ASCII name | the picture or sound; a series' volumes share one folder |
| A deck | `Workspaces/Presentations/<id>.lampdeck` | the deck file |
| A deck image | `Workspaces/Presentations/Assets/<file>` | the image |
| A Mac workspace file | `Workspaces/<relative path>` | the file |

The canonical bytes are the phone's. The Mac keeps converting personal modules
through the adapter on the way out, and back on the way in. A `lamp-modules`
build drops into its kind folder unchanged.

Anything else is outside the library and is never adopted:

- hidden files, which covers iCloud's `.name.icloud` placeholders;
- legacy module formats (`.db`, `.db.zlib`, `.json`);
- the bundle and its old index;
- anything under the deck folder that isn't a deck or a deck image.

The bundle keeps the archive's path but uses format version 4. Archive readers
accept only 1 and 2, so an old client refuses the bundle with "Unsupported sync
archive version" and stops. It never reads an archive with no modules in it
and concludes the library was deleted. bf checked the shipped Mac reader and
ios-92 the shipped phone reader. Both validate the version before reading
entries, and neither writes after a failed read.

## Batch 1, in core

### Layout

```swift
public enum LampSyncFileKind: Hashable, Sendable {
    case module(LampSyncContentKind), devotionalMedia, noteMedia, bookMedia, commentaryMedia, dictionaryMedia
    case deck, deckAsset, workspaceFile, writingReview, writingDocument
    public var isMedia: Bool     // all media kinds and deckAsset
    public var isListed: Bool    // module, deck, writingReview
}

public enum LampSyncFolderLayout {
    public static let bundlePath: String                  // "lamp-bible.lampsync"
    public static let listedDirectories: [String]         // the kind folders and the deck folder
    public static func modulePath(kind:moduleID:) throws -> String
    public static func devotionalMediaPath(moduleID:devotionalID:filename:) throws -> String
    public static func bookMediaPath(moduleID:path:) throws -> String
    public static func commentaryMediaPath(moduleID:filename:) throws -> String
    public static func dictionaryMediaPath(moduleID:filename:) throws -> String
    public static func deckPath(deckID:) throws -> String
    public static func deckAssetPath(filename:) throws -> String
    public static func workspaceFilePath(relativePath:) throws -> String
    public static func kind(of path: String) -> LampSyncFileKind?
    /// The module ID the server knows the file by: the adapter's rewritten
    /// ID for a personal module, the mapped per-set ID for highlights. Never
    /// the ID an app uses locally.
    public static func remoteModuleID(of path: String) -> String?
}

extension LampSyncContentKind {
    public init(_ kind: LampModuleKind)                   // the folder a kind lives in
}
```

**A module file's stem is its content ID**: `<Kind>/<id>.lamp`, as
`modulePath` builds it and `remoteModuleID` reads it back. A file whose stem
names another module is refused on download (`matchesContentIdentity`), never
misread. The Mac's installed files are named by a storage key, so the Mac
places them by `LampInstalledModuleFile.syncPath()`, from
`LampLibrary.installedModuleFiles()`, never by filename. That list holds
only files at their module's storage key, the ones the library reads, so no
module reaches the plan with two files.

**A retired alias is outside the layout.** `Notes/bible-notes.lamp` is the
copy the old sync left under notes' former ID, merged into `notes` long ago
(`LampSyncModuleFiles.canonicalIdentity`). `kind(of:)` returns nil for it, so
no pass lists, adopts or installs it. Adopted, it would arrive as a second
notes module of old notes, and bring back any deleted before the ledger
existed. The migration drops it as bookkeeping and leaves it where it is.

### Membership

```swift
public struct LampSyncLibraryManifest: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let path: String
        public var presentSince: Int64?     // latest add or write, ms since 1970
        public var revision: String?        // the provider's revision for that write
        public var deletedAt: Int64?
        public var deletedRevision: String? // the copy the deletion was of
        public var kind: LampSyncFileKind? { get }
        public var isMember: Bool { get }   // written after its latest deletion; equal times delete
    }
    public static let tombstoneLifetime: Int64              // 180 days, in ms
    public init()                                           // empty; no init from a listing
    public var members: [Entry] { get }
    public var tombstones: [Entry] { get }
    public var paths: Set<String> { get }
    public func entry(at path: String) -> Entry?
    public func recordingWrite(_ path: String, revision: String?, replacing previous: String?, at time: Int64) throws -> Self
    public func adopting(_ path: String, revision: String, at time: Int64) throws -> Self
    public func removing(_ path: String, at time: Int64, revision: String?) throws -> Self
    public func merged(with other: Self) -> Self
    public func pruned(now: Int64, present: Set<String>) -> Self
}
```

**Membership covers user content.** Modules an app bundles are never
published and never offered to the plan: the manifest plus each app's own
bundle is that client's library. The phone keeps its bundled modules in a
database outside the pass, so a bundled module another client published would
arrive as a member it doesn't hold, and download as a duplicate user module.
`installedModuleFiles()` never lists them: they have no file of their own.

**Revisions.** `revision` is the provider's revision for the latest write. On
WebDAV that's the ETag. On the folder provider the store's revision is the
content digest, so there the two coincide. There's one field and one
comparison rule. A revision is meaningful only within one provider, so
clients key their per-path records by provider (see
`LampSyncBackendTransition`). A switch starts with no records, and a file with
no record is downloaded and compared by value, never written over.

**Recording a write.** `previous` is the revision the write was conditioned on,
or nil for a file created where none was.

- When the manifest still holds `previous`, the write is that revision's
  successor, and is stamped `max(time, presentSince + 1)`. A slow clock can't
  make the later write lose.
- Otherwise the later `(time, revision)` stamp wins.

Pass `time` as the later of now and the copy's save time, so a copy saved after
a deletion comes out a member.

**Merging** keeps the later of each stamp: by time, then by revision. It's a
join, for reconciling iCloud conflict versions of the bundle.

### What a pass does with each file

```swift
public enum LampSyncFilePlan {
    public struct Local: Equatable, Sendable {
        public let path: String
        public let changedSinceUpload: Bool   // own export vs. its last upload or install
        public let lastRevision: String?      // last installed or written, this provider only
        public let savedAt: Int64?
    }
    public struct Plan: Equatable, Sendable {
        public var downloads: [String]
        public var merge: [String: String]               // both changed: reconcile, upload under this revision if it differs
        public var uploads: [String: LampSyncWriteCondition]
        public var deleteLocally: [String]
        public var adopt: [String: String]               // record with `adopting` once installed
        public var tombstone: [String: Int64]            // record with `removing`
        public var reap: [String: String]                // delete under this revision, after the bundle is written
    }
    public static func plan(manifest:local:deletedLocally:listing:) -> Plan
    public static func listing(in store: any LampSyncRemoteStore, manifest:) async throws -> [String: String]
}
```

**The invariant batching depends on.** A file and the manifest disagreeing
means the file changed, and is compared by value. It's never a conflict and
never a loss. A pass writes its files, then makes one bundle update recording
everything. A pass that ends between the two leaves files the manifest doesn't
know, and the next pass on any device adopts them. Lean:
`anUnknownFileIsAdopted`, `deletingNeedsATombstone`.

**Change detection** compares the listed revision with `lastRevision`. On WebDAV
the listing's ETags are the truth. On the folder provider, `listing` takes a
member's revision from the manifest, so evicted files are never read. Only a
file the manifest doesn't record as a member is asked for its revision: one
dropped in, or one put back. On the folder provider that read covers one file.
A pass that overwrote a file there and ended before the bundle said so is found
by the device that sent it: its next pass that syncs the file asks for it, and names it where
it is exactly what was sent and the bundle still names the copy replaced. Until
then no other device fetches it. Lean: `ownWriteIsUnnamed`, `nameOwnWrite`.

iCloud fills a folder file by file, so the bundle can come before a file it
names. The older file there is read as the one named, and a device with changes
of its own would send them over it and name them in the newer copy's place. So
on a folder a file isn't sent while the manifest names a copy this device never
had and the send wouldn't go over it. Having read it as one of the file's other
copies counts as having had it. The pass leaves the file as it leaves a held
one, and reports no failure. Nothing tells a late copy from a lost one, so the
wait ends by the device's own clock, a day after it began
(`LampSyncBundlePass.namedCopyWait`), and the file then goes up without it. The
day can pass with Lamp closed, and iCloud bring the file only once it opens, so
the first pass to find the day gone notes the time in the records and holds the
file too. It may go two minutes later (`namedCopyGrace`), at the next pass after
that, which can be half an hour off where the wait between passes has grown.
After an hour of waiting the person is told. Lean: `namedCopyWait`.

The older file is taken in where nothing here is newer, and left alone where
the copy here was made from it. Nothing but a read tells when the named one has
replaced it, so the pass owes another (`Outcome.otherThanNamed`), and each that
finds the older one again writes nothing and refreshes nothing. One that never
comes keeps a pass owed while Lamp is open.

A pass owes another when it ends with work it took up and didn't carry: a
failure, a deletion put off, a send held for a named copy, a path that changed
or couldn't be read during the pass, or a file read that wasn't the copy named.
Core says so in one place (`LampSyncLibraryPass.Result.needsAnotherPass`), with
the library's own reasons added, and an app adds only those that it alone can
know. Both wait longer each time, up to half an hour. That spaces out only the
passes made for what is owed: on the phone a bundle that has moved, or an edit
not sent, still brings one at each poll. A writing held until its picture is
mended, a path withheld and a file missing on the server owe nothing, nor does a
picture not there yet, which may never be sent. Lean: `owesAnotherPass`.

What this doesn't cover. In all but the last two, the later write is named as
it always was:

- A bundle that comes during a pass. The check uses the manifest the pass
  opened with. One that names a newer copy before the pass updates the bundle
  isn't looked at again, and the later time wins.
- A clock set back by more than a day during a wait, or the other device's fast
  by more than a day. The file goes into the folder, but the manifest goes on
  naming the other copy. The change stays on the device that made it until real
  time passes the fast date and it is sent again. Dated past the copy named, it
  would change what every write does (`recordingWrite`), and a bundle that comes
  during the pass would still end the same way.
- A library reached both as a folder and through a server. The server's own
  revisions are named then, and no copy in a folder can be told to be theirs,
  so a file named by one isn't waited for.
- Two spellings of one name, as `Outline.md` and `outline.md`, made on two
  devices. The manifest is asked for the path as it is spelled here. On a folder
  that ignores case the send can land where the other's file belongs.
- A device whose records are lost, or last written by an older Lamp. It begins
  a wait again.
- A file sent over a copy the manifest doesn't name, by a pass whose bundle
  write then failed. What it replaced isn't the one named, so the next pass
  doesn't name it, and no other device fetches it until it is next edited.
- A file no folder listing reaches, such as a writing's documents. It is asked
  for its own revision, so the older one is taken in where there is none here,
  and then agrees with itself. The newer one is found by the next pass that
  something else starts.

**`changedSinceUpload`.** After a merged download, record the digest of
your own export when the file accounts for every row you hold, its module
record won and nothing changed concurrently. That lets different encodings
of the same content settle. A conflict set aside waits for the reader.
A skipped incoming row alone requires no upload.

A stable merge offers each missing or later row. Each source's path record
remembers the latest mark per key across installs and uploads. A new key,
a changed mark or a winning module record the file lacks sends the export
in this pass, conditional on the downloaded revision. Until that succeeds,
keep the downloaded digest so a refusal or a missing revision leaves work
for the next pass. If all offers repeat and the module record agrees,
record the local export as agreed. This stops two peers that refuse
different rows from trading their exports indefinitely.

Exports are byte-stable on
both clients, with every query totally ordered and keys sorted. The SQLite
version in an export's header re-uploads each personal module once after an OS
update, and that's accepted.

**Media.** Media is immutable by path, never probed, never merged, and
uploaded only `.ifAbsent`.

- A copy held here is done.
- An absent copy is fetched, and a 404 means not uploaded yet.
- An `.ifAbsent` refusal over different bytes is a conflict for the executor
  to report. The plan can't see bytes.
- Tombstoned media is reaped by the deleting device against the recorded
  revision. If that device fails, the file is an orphan nobody lists, and it
  never comes back.

**Reaping.** Delete each file in `reap` conditionally, and only after the
bundle that tombstones it is written.

- The deleting device reaps at the revision its listing shows.
- Later reapers match the deleted revision or the last recorded write.
- A copy at any other revision was put back by hand, and is adopted.
- A tombstone for a listed kind is pruned only once its file is gone.

**Workspace files** (Mac only): pass HEAD results for the manifest's workspace
members in `listing`. They're planned like listed files.

### Settings, ledgers and membership in one small object

```swift
public struct LampSyncSettingsBundle: Equatable, Sendable {
    public static let formatVersion: Int                   // 4; 3 is moved (see "Format 4")
    public var userSettings: Data?                         // iOS settings database
    public var macSettings: Data?                          // the Mac's synced settings.plist keys
    public var preferences: LampSharedPreferenceLedger
    public var personalDeletions: Data?                    // per item; separate from the per-file manifest
    public var deckDeletions: Data?
    public var planProgress: Data?                         // plans followed and readings finished, both apps
    public var bookReading: Data?                          // where each book was left, and its bookmarks, both apps
    public var manifest: LampSyncLibraryManifest
    public func encoded() throws -> Data                   // zlib {"formatVersion":4,"entries":[],"bundle":{…}}
    public static func decode(_ data: Data) throws -> Self // .isArchive, .isFormatThree, .unsupportedVersion, .damaged
}

public enum LampSyncSettingsStore {
    public struct Snapshot: Equatable, Sendable { public let bundle; public let revision: String }
    public enum StoreError: Error, Equatable { case notMigrated(revision: String?), unversioned, tooManyAttempts }
    public static func read(from:knownArchiveRevision:) async throws -> Snapshot?
    public static func hasChanged(since:in:) async throws -> Bool
    @discardableResult
    public static func update(in:attempts:_ change: (inout LampSyncSettingsBundle) throws -> Void) async throws -> Snapshot
}
```

- `read` saves the body to disk and unpacks only its header until it knows the
  body is a bundle. Before migration that body is the whole library. While the
  server still reports `knownArchiveRevision`, it answers `notMigrated` from
  one HEAD.
- `update` is the only read-merge-retry.
  - `change` may run more than once, against newer bundles, so it only
    computes. Apply its result after `update` returns.
  - An error thrown by `change` comes out unchanged and is never retried.
  - A change that changes nothing writes nothing.
  - With nothing at the path it starts from an empty bundle, written
    `.ifAbsent`.
  - Use the returned revision for the rest of the pass, and never re-probe
    after your own write.
- **One update per pass**, never one per file. The Mac and the phone have both
  committed to that shape.
- **Refusals.** `LampSyncConditionalWrite.isRefusal` recognises
  `WriteError.conflict`, WebDAV's `preconditionFailed`, and any error adopting
  `LampSyncRefusal`. An app that wraps store errors in its own type must adopt
  it, or rethrow core's. Otherwise a refusal reads as a failure and `update`
  never retries. The phone had exactly this bug, now fixed.

**Plan progress** is `LampSyncPlanProgress`, in LampCore: for each followed
plan and each finished reading, when it was last set and last cleared, joined
by the later of each. A tie keeps the tick. It is a join rather than the
three-way merge the apps' own settings use: an app from before it decodes
the bundle, passes over the key, and writes the bundle back without it.
Merged three ways, that absence would read as every reading unticked on
another device. Joined, it says nothing, and the next client's
`Contribution`, which carries its whole ledger every pass, puts it back
(`aDroppedPartIsRestored`). Each app keeps its ledger in the same
transaction as its plan tables, records a change stamped after the time it
overrides (`stampSet`, `stampCleared`), seeds what it already holds with
`recordHeld` (0 where it kept no time, but 1 on the phone, since an iPhone on
2.0.1 or earlier that has synced before records a plan arriving at 0 as chosen
then), and applies a joined ledger with `changes(toApplyTo:selected:)`
(`planApply`), which takes nothing away without a clearing later than the
app's own copy. The phone raises a followed plan at 0 to 1 before it sends its
ledger. It sends none while it can't read its own, and a 0 in the library's
then stays. Applying a ledger never moves the time of its settings row, which
decides between two devices' settings.

**Book reading** is `LampSyncBookReading`, in LampCore, a join for the same
reason: for each book, where it was left (section, first block in view, the
start of that block's text, and when), and for each bookmarked section a plan
mark. The later position stands whole, ordered by time, then section, block
and anchor, so two devices keep the same one whichever way they exchange
(`joinPosition`). The anchor is how a reader finds the block again when a
rebuilt book numbers its blocks differently:
`LampBookReadingPosition.blockIndex(in:)` opens at the block that still starts
with it, or the nearest that holds it, and the position stays as recorded. A move is stamped after the
position it replaces (`stampPosition`), and a position already held records
nothing, so opening a book where another device left it doesn't make that
place newer. It is also each app's own record:
`LampBookReadingStateStore` keeps it in the defaults under
`books.readerState`, so a change and what the pass contributes are one write.
The store reads the Mac's unversioned format from before sync, holding its
bookmarks since 0, so that any recorded removal outranks them. A pass
contributes `ledger()` every time, and `merge(_:)`s the written bundle's part
back. `books.readerState` is not in `LampPortableSettingsCodec.syncedKeys`:
the Mac's settings plist replaces a value whole with the newer copy, which
would undo the join.

### Deleting

`LampSyncRemoteStore.delete(path:condition:)` deletes a file only while it is
still at `condition`.

- A file already gone counts as deleted.
- A file at another revision is a refusal, and stays.

The default throws `deleteUnsupported`, so a store that hasn't implemented it
fails its reaps visibly rather than never reaping. `LampWebDAVStorage` sends
DELETE with the PUT's preconditions. Each app should test that its own store
implements it rather than inheriting the default.

## Batch 2, in core

### The folder store (done)

`LampSyncDirectoryStore` runs the folder provider through the same pass as
WebDAV, so `LampSyncArchive` and `LampSyncFolderPublisher` can retire.

- It takes a plain, already-accessible folder URL. The caller holds the
  security scope for the store's whole lifetime, which is now the whole pass.
- No write makes the folder. A first sync makes it once, as it starts, with
  `makingRoot`. A device that has synced there before uses `requiringRoot`, and
  a missing folder throws `missingRoot`, so a disk that isn't mounted or an
  iCloud Drive signed out of loses nothing. `LampSyncLibraryPass.requiringItsFolder`
  chooses between them, for a client's own reads, claim and move as for the
  pass. A wrapper forwards `LampSyncRootedStore`. An old Mac installation whose
  only trace of an earlier sync is its settings counts as a first sync there.
- `init(root:downloadTimeout:conflictVersions:startDownloading:)`. The last two
  default to iCloud's own (`NSFileVersion`, `startDownloadingUbiquitousItem`)
  and exist so tests can stage conflict versions and make an evicted file
  arrive without iCloud. On iOS the explicit start must come before the wait,
  because a coordinated read of an evicted item doesn't reliably trigger the
  download.
- Its revision is a quoted content digest, so its revisions meet the
  strong-ETag checks. Its `list` reports none: `LampSyncFilePlan.listing` fills
  them from the manifest, so an unchanged library is listed without reading a
  file.
- It ports `LampSyncFolderPublisher`'s iCloud handling: an evicted file is
  downloaded first and one that never arrives is an error, never absent;
  unresolved conflict versions stop a file, but for a caller that merges them; a
  placeholder appearing mid-write is a refusal; so is a conflict version the
  written bytes were merged from that has gone since; links are refused before and
  inside coordination; every write and delete checks its condition inside its
  coordinated block (`directoryWrite`, `directoryDelete`). Versions can also be resolved with
  nothing written, where the file is still the copy that was read
  (`directoryResolve`). Its `list` says which files have versions.

### Copies written at once (done)

iCloud has no server-side condition, so two devices can both write the bundle,
and iCloud keeps the loser's as a conflict version. The bundle's are merged as
below. Those of some content files are settled by the pass, as the next section
says, and any other file with versions stops.

```swift
public protocol LampSyncVersionedStore: LampSyncRemoteStore {
    func readWithVersions(path:into:) async throws -> (current: LampSyncDownloadedFile?, versions: [LampSyncDownloadedFile])
    func resolveVersions(of:writing:ifRevision:resolving: Set<String>) async throws -> String
    func resolveVersions(of:keeping:resolving: Set<String>) async throws
    func hasVersions(path:) async throws -> Bool
}
```

- `LampSyncSettingsStore.read` returns `Snapshot.versions`, each a decoded
  bundle and the revision of its bytes. A version that isn't a format-3 bundle
  throws `unreadableVersion`: merging it is impossible and dropping it loses a
  write (`versionMerges`).
- `update(in:attempts:mergingVersion:_:)` folds each version in, runs
  `change`, and writes through `resolveVersions`, which resolves exactly the
  versions it merged, named by their bytes. They all have to be there still
  when the write has its turn, or it refuses and reads again: one that has gone
  may have been discarded, with what it said was deleted
  (`aWithdrawnVersionIsNeverWritten`). One that arrived after the read
  stays for the next. Merged versions are written even when nothing changed,
  or they would stay forever. With no `mergingVersion`, versions throw
  `versionsNeedAMerge` and nothing is touched (`settingsWrite`).
- `LampSyncSettingsBundle.merge(version:)`, in LampCore, joins the manifest,
  the shared preferences, both deletion ledgers, plan progress and book
  reading, and keeps the current copy's `userSettings` and `macSettings`. The
  joined parts come out the same whichever copy iCloud kept as current
  (`versionMerge`, `planVersionMerge`, `readingVersionMerge`). An unreadable
  ledger doesn't stop this merge: of two personal, plan-progress or
  book-reading ledgers the readable one stands, and an unreadable deck ledger
  leaves this copy's. So the library pass checks the ledgers first, below.
- **The ordinary pass never runs beside a version** (`copiesStep`,
  `thePassRunsOnlyFromOneBundle`). A run that finds versions merges them in a
  write of their own, before the pass gathers or plans anything. Only what a run
  does as it starts comes earlier: recovering the Mac's settings journal, and
  noting the server and account. The
  Mac then goes on to the pass from the one bundle. It touches no defaults in
  the merge, and moves no workspace folder to the Trash on that run. A client's
  part prepares for one write, so its run ends with `PassError.mergingCopies`,
  and the next is the ordinary pass. A version that comes during the pass ends
  it in the same way, with no bundle written. Nothing in the library's revisions
  need change to prompt that next run, so a client asks for it itself. The phone
  goes straight on to it in the same call once it has combined the copies, so
  nobody is told. Where copies come again, or went before they could be
  combined, its poll makes another pass after a wait, and asks the server
  nothing until then. The wait is 30 seconds at first and doubles each time the
  poll's pass ends there again, up to eight minutes, until a pass finishes. An
  edit's own pass, or one the person asks for, doesn't wait. The poll also does
  nothing while a pass is running.
- A client prepares its merge from the current copy with the versions merged
  in, in the update's own order, and the update goes ahead only where its
  result and its versions are the same (`foldVersions`, `preparationStands`).
  The part joins the copies alone and leaves its own store as it was. One of
  them can be discarded before the write, and what was taken in from it would
  then go out as the device's own. The ordinary pass that follows brings the
  result in, as it does any bundle, but leaves a shared preference that isn't as
  the phone last agreed to the preferences' own merge. An ordinary pass can still take a
  setting an unfinished one brought from the library for a change made here, and
  two phones can hand an old setting back and forth. Readings and followed plans
  aren't judged so: only the plan ledger's dated marks clear one.
- Three things stop the merge with no bundle written and every copy left
  (`copyMerge`). They are looked for before a client's part hears of the
  versions, and again in the update, where the copies can have changed:
  - A version's ledger that can't be read, unless the current copy holds the
    same bytes, and an unreadable ledger of the current copy's where the version
    has a different one (`unreadableVersion`, with the revision of the copy it
    is in). Taking the readable one would bring back what the other says was
    deleted, and a client writes its own over one it can't read. An unreadable
    ledger in a bundle without versions still doesn't stop a pass.
  - A name both copies hold in two spellings that look alike and differ in their
    bytes (`PassError.copiesSpellANameTwoWays`), in the manifest or in any of
    the four ledgers. Lamp keeps two items so named apart, and a dictionary
    doesn't, so the joined entry would put the deletion of one on the other.
    One case is let through: a manifest path both record the same deletion of,
    with all four stamps equal. The joined entry is then the current copy's,
    unchanged (`theSameDeletionRespelledChangesNothing`).
  - On the Mac, a version whose `userSettings` differ from the current copy's
    (`PassError.copiesNeedThePhone`). Only a phone can merge those, so the Mac
    waits for one that has this merge. If none ever syncs, it stays stopped.
    It compares the bytes of two SQLite files, and a file's bytes depend on its
    history too, so equal settings in two different files also wait for a phone.
- Each app merges its own settings from `Snapshot.versions` before the write,
  **without a base**: after a lost write, a device has recorded its own write
  as the base, which the current copy never saw, so a three-way merge undoes
  its edit. The phone folds the copies into a scratch database, oldest row first
  and rows of one date by their bytes (union of readings, settings field by
  field), and joins the shared preferences by the time each was set. The row it
  writes says what they say. Its own settings are neither read nor written. A
  phone in dispute over a shared preference has its choice in the row alone. A
  phone that has yet to take one has an old value there, and the two look the
  same, so combining copies on another phone, or stopping before the pass that
  follows, can lose a choice the preferences don't have yet. The
  Mac doesn't merge its own settings, by design: every synced `settings.plist`
  key is a preference with no join (a font size, a chosen module), and a union of
  `modules.hiddenIDs` would make un-hiding impossible. So the current copy's
  `macSettings` stands, and a setting changed on the losing Mac may need
  setting again. Don't add a plist union. An app whose participants are prepared before `update` must check,
  in `mergingVersion`, that each version is one it prepared with, and throw
  as for a moved bundle otherwise, or a version arriving in between is
  resolved without its settings merged.
- So the shared preferences can join without a base, each field now carries
  `modifiedAt`: the device's time, raised past the field it replaced
  (`preferenceStamp`). A field without one, from before, counts as earliest
  and encodes as it did.
- A wrapper around the store must adopt `LampSyncVersionedStore` and forward
  it. Without it, the plain `read` refuses the bundle at the first conflict:
  the pass stops visibly rather than writing over a version.

### A content file with other copies (done)

Two devices can also write one content file at once. iCloud then keeps one at the
path and the other as a version of it. In a new folder it can instead rename one
to sit beside the path ("notes 2.lamp"), with the bundle naming that one. For
`Notes/notes.lamp`, `Writing/writing.lamp` and the editable modules held here, the
pass settles them (`LampSyncFileCopies`) in place of whatever it had planned for
the file:

1. It reads the file at the path and every version. It looks beside the path only
   where neither is the copy the bundle names. A file there counts if its bytes
   are the ones named, whatever it is called, and if nothing here is held or was
   deleted under its name (`besideMayBeTheNamed`).
2. It asks of every copy first whether all of it can be kept here, and stops with
   nothing changed if not. Then each other copy is installed as a download, and
   the copy at the path last. Not a version with the same bytes as the file at the
   path, nor the copy a deletion was of, unless the bundle names that one as the
   member again (`settleTakes`). That copy isn't taken in at the path either, but
   written over with another. With versions and no other, the file is left alone
   and shown as unresolved.
3. The last answer decides (`settleStep`). Where the library holds more than the
   file, it is sent over it, whatever was offered before. Where the file has
   everything, nothing is written. Where a copy couldn't be taken in whole, or
   something changed here meanwhile, nothing is written or resolved and another
   pass is owed.
4. The bundle names the result in place of the copy it named, if this device sent
   that one, wrote over it or has taken it in to settle the file, and otherwise of
   the one at the path (`settleReplaces`). Nothing else counts as having had it
   (`copiesHad`), and what does is saved before the send. In place of the copy
   named, the result is the later write however fast the clock that stamped the
   other. With nothing sent, the copy at the path is named only if it is still
   there.
5. Once the bundle names the result, the versions read are resolved. Their bytes
   were kept on this device before any copy was taken in, or nothing was. They
   stay for 30 days, within 200 MB in all, and nothing reads them back. Any
   version that remains owes another pass. The file beside is left where it is.

Words saved in the same second in two copies are set aside for the person, as from
any download, and the versions are then resolved with this device's words in no
file until someone chooses. Where other words already wait for that choice they
stay, and the file is left as it is.

A pass can stop between these, and does after its send where the bundle has other
copies of its own by then. What was sent can have gone over the very copy the
bundle names. Any device that had that copy settles what is left alone, and the
others then fetch the result (`aDeviceThatHadTheNamedCopySettlesAlone`,
`theOthersThenFollow`). Until one of them syncs, another device leaves the versions
as they are and owes a pass. If none ever does, a device with nothing to send waits
for good, and one with an edit sends it. Nothing is lost. Lamp 0.1.2 and earlier
keep no list of what they had, so after an update an older copy counts only once
this device writes over it, or sends or settles it again.

When the store confirms a write, the pass notes the copy sent and the one it was
conditional on. Naming that write would have put it in the other's place, so a
settled result may take that name too (`aSettleOverAnOwnWriteNamesBothAtOnce`). A
creation notes only itself. A kill before the records are saved loses what an
ordinary write noted, and so does an erase replayed after a kill in the first
settle that follows it.

A note under an old ID whose verse was deleted at or after its save is never
offered, so what a device offers the others accept. Without that two could send for
ever. A file the bundle names by a revision that isn't a folder's isn't settled,
and is shown as unresolved.

Files of other kinds stop at a version: highlight sets, review marks, decks, a
workspace's files and read-only modules. A pass that has to read or write one names
it as a failure. A read-only module's versions are resolved where each has the same
bytes as the file. A file with versions that the bundle doesn't name is a failure
too, and is neither adopted nor resolved. One under a deletion is left without a
word.

### A library nobody has migrated (done)

A folder the Mac keeps has no archive at the bundle path: the folder publisher
writes the portable backup's files loose, sealed by `lamp-sync-snapshot.json`.
So nothing at the path no longer means a new library. With nothing there,
`read` lists the root and answers `notMigrated(revision: nil)` if it finds
`lamp-sync-snapshot.json`, the portable `manifest.json`, the phone's `UserData`
folder, or any file in a kind folder (`emptyBundlePath`). `update` never
creates a bundle over an earlier library; only the migration does. The same
rule holds on WebDAV, where it costs one listing and only when there is no
bundle.

So a pass starts with `readOrClaim(from:knownArchiveRevision:)`, not `read`.
In a new library it writes an empty bundle `.ifAbsent` before any file. A
pass that wrote its files first would find them at its closing `update` and
be told `notMigrated`, on every pass. A device that loses the claim reads the
winner's bundle (`bundleRead`).

### A library only the phone kept (done)

Decided by the user on 20 October: the phone may migrate a library only it
kept. `earlierLibrary(in:)` says who kept one:
- `.mac` if the Mac's seal or portable manifest is at the root. Its files are a
  backup's layout, so only the Mac's migration moves it, and the phone keeps
  waiting.
- `.phone` otherwise, when the phone's `UserData` folder or any module file is
  there. The phone's files are already the per-file layout, named by their
  IDs.

`migratePhoneLibrary(in:)` claims a `.phone` library with an empty bundle,
`.ifAbsent` as `readOrClaim` does, and the next pass adopts its files and
downloads or merges them by value. Nothing else claims one: `readOrClaim`
still throws `notMigrated` there (`mayClaim`). The phone asks first, and asks
the person to update their other devices. Its iCloud sync before 1.2.0 never
reads `lamp-bible.lampsync`, so an un-updated device doesn't stop at format 3
the way it does on WebDAV. It keeps writing loose files and
`UserData/user-settings.db`, which the new sync ignores, and what it deletes
comes back. The same holds on a folder the Mac migrates.

The Mac never claims a `.phone` library during a pass. It reports it and offers
joining as an action the person takes once. The Mac publishes the whole
library, so a background join of the wrong folder would republish everything
into someone else's library.

On the folder, a revision is the quoted SHA-256 of a file's bytes. A phone
whose earlier records hold the digest of what it installed can seed
`lastRevision` from them and compare without downloading.

**On WebDAV** (decided by the user the same day, in the iOS session: both
providers). The shipped phone publishes a settings-only archive to an empty
server: its settings database, the legacy manifest, the shared preferences
and the empty portable manifest every new archive starts with. Its modules
are loose files. So a library only the phone kept has an archive at the
bundle path.
- `earlierLibrary(in:)` judges an archive by its entries
  (`earlierLibrary(ofArchive:)`): the phone's if it holds nothing but those
  four, the Mac's otherwise. Any entry the phone never writes settles it, so
  the archive is judged from its first 256 KB, asked for by Range
  (`readPrefix`). The judgement uses every path that start reaches, wherever
  it stands, since the encoder fixes no order for an entry's fields. An
  earlier version looked only at the first entry's leading `path` field. The
  encoder escapes `/` and orders fields at random, so that version never
  fired, and every archive was downloaded whole.
- Only an archive whose start settles nothing, which means a phone's small
  one, is read whole. A wrapper around a store should forward `readPrefix`,
  or it reads the whole file.
- `migratePhoneLibrary(in:)` replaces a phone's archive with a bundle carrying
  its settings and shared preferences, written `.ifRevision` of the archive it
  judged. If the Mac publishes in between, the write is refused, the phone
  judges again, and stops.

### The Mac's one-time migration (done)

```swift
public enum LampSyncLibraryMigration {                    // LampCore
    public enum Fate { carried, republished, inPlace, dropped, unknown }
    public static func fate(of path: String) -> Fate
    public static func firstBundle(from archive: LampSyncArchive) throws -> LampSyncSettingsBundle
    public static func migrate(in store:, imported archive: LampSyncArchive, revision: String?) async throws
        -> LampSyncSettingsStore.Snapshot
}
```

The earlier proposal wrote every library file `.ifAbsent` from the archive,
converted by the Mac, before the bundle. That's replaced by something
smaller. The migration writes only the first bundle, carrying what lives
nowhere else under B. The Mac's next pass publishes the library from the
library, as every pass does. Every byte the Mac would have converted, its
pass already produces: installed modules by `syncPath()`, personal modules in
the phone's format, media, decks and workspace files. Files already in the
per-file layout, the phone's and the compatibility publisher's, are adopted
by that pass.

The Mac's sequence:
1. Run the old pass's import to completion, and keep what it read: on
   WebDAV the archive and its revision, on a folder the captured tree
   (`LampSyncFolderPublisher.capture`) with `revision` nil.
2. Ask the person, saying to update their other devices first.
3. `migrate(in:imported:revision:)`.
4. Run the new pass, starting with `readOrClaim`, which now finds the bundle.

`importAgain` means the archive moved since step 1: import again and retry.

What each entry of the archive or tree becomes (`entryFate`):
- **Carried** into the first bundle: `settings.plist` → `macSettings`,
  `UserData/user-settings.db` → `userSettings`,
  `Settings/shared-preferences.json` → `preferences`, `Deletions/ledger.json`
  → `personalDeletions` (carried as it is; a pass that can't read it skips
  it), `Workspaces/Presentations/deleted-decks.json` → `deckDeletions`.
  Ledgers go into the bundle, never into files: a ledger written as a member
  file is won, not merged, so two Macs deleting different decks would lose
  one deletion. The deck ledger left in the deck folder is never adopted
  (`aLedgerInAListedFolderIsNeverAdopted`).
- **Republished** by the Mac's next pass: `Modules/`, `Study/`, `Media/`,
  `Compatibility/` modules, `Workspaces/`, and the portable writings
  `Devotionals/*.json`.
- **In place**: a file already in the per-file layout, such as
  `Translations/kjv.lamp` or `Writing/daily.lamp`, which the pass adopts. One
  at format 3's writing paths, such as `Devotionals/daily.lamp`, is copied to
  format 4's first (see "Format 4").
- **Dropped**: the old layout's bookkeeping. That covers the legacy and
  compatibility manifests, the portable `manifest.json`, the folder seal, the
  archive index, any hidden file such as Finder's `Media/.DS_Store`, and the
  retired notes alias `Notes/bible-notes.lamp`.
- **Unknown**: anything else stops the move before it writes, naming the path.

When it writes (`macMigrationStep`):
- On WebDAV, over the archive `.ifRevision` of the revision imported, and
  only if the imported archive is the Mac's (`archiveKeeper`).
- On a folder, `.ifAbsent`, and only if the folder is the Mac's
  (`earlierLibrary`).
- A bundle already there is returned, so a second run, or a second Mac,
  writes nothing.

Before asking, the Mac can name everything that would stop the move with
`unplaceableEntries(in:)`, so a stray file is reported up front, not found by
a refusal. The fates are tested against a real `exportPortableBackup`, with
what the Mac and phone add beside it. The Mac's own workspace and
compatibility exports should be checked the same way in the Mac's tests.

The migration's `macSettings` is only a starting point. It's the same bytes as
`settings.plist`, a snapshot of `syncedKeys`, and every pass re-encodes it
from the live defaults.

`macSettings` carries only the synced `settings.plist` keys
(`LampPortableSettingsCodec.syncedKeys`). The Mac's highlight set to module
mapping is not among them: it lives in the Mac's defaults and is re-derived
from each remote highlight module's `highlight_meta.id`. Under B an unchanged
module isn't downloaded, so with no local record for a set the Mac must read
that set's remote module rather than mint an ID, or it publishes a duplicate.
That's the Mac's per-path record store, not the migration's.

Nothing old is deleted. The archive is replaced; a folder's old tree stays.
Its `Devotionals/*.json` are not `.lamp`, so the listing skips them, and its
`Workspaces/` already is B's workspace layout. The Mac's folder sync before
B, still running on another Mac, stops at the new files: its seal no longer
matches what it captures. It never deletes, so it can't wipe the new layout.

Devices still on format 1 or 2 stop receiving deletions once the bundle is
written. Today the deletion ledger travels inside the archive, which they
read; in format 3 it's in the bundle, which they refuse. Nothing is
corrupted, since the Mac's ledger suppresses those items on import, but
deleted items linger on the old device until it's updated. So the Mac asks
the person to update their other devices first, and confirms before it runs.

## Step 1, streaming (done)

- `LampSyncRemoteStore.read(path:into:)` and `write(fileAt:to:condition:)`
  stream bodies to and from disk.
- `writeAndConfirm(fileAt:…)` confirms by a digest of a read-back streamed to
  disk.
- `LampSyncArchive.writeCompressed(to:)` and `decode(compressedFileAt:)` pack
  and unpack one entry at a time.
- With 200 MB of module bodies, peak memory fell:
  - packing, from 1,244 MB to 305 MB;
  - reading, from 797 MB to 321 MB.

## Decisions the user made (20 October)

- B covers the folder (iCloud Drive) provider too. Both providers run one
  per-file pass, and `LampSyncArchive` and `LampSyncFolderPublisher` retire.
- A deletion is remembered for 180 days. A device offline for longer brings
  deleted files back once.
- Old app versions stop syncing at the switch. They refuse format 3 rather than
  misread it. There is no compatibility layer.
- A library only the phone kept is migrated by the phone, once the person
  agrees; one the Mac kept waits for the Mac.
- Relayed through the iOS session: no dry run, so the migration runs on the
  original library folder, which the user has backed up; and the phone's
  design B build is version 1.2.0.

## What the model has

These are in `Verification/SyncMerge.lean`, with conformance tables against the
Swift.

- **The manifest merge**, a join of stamps: `mergeManifestEntry`, `laterStamp`.
- **Membership.** Equal times delete. A write after a deletion is a member.
  Adoption never undoes a deletion, and a copy put back is adopted.
- **Successor writes** are stamped later.
- **The plan:** `filePlanAction`. No local deletion happens without a
  tombstone. An unknown file is adopted. A file with no record is never
  written over.
- **Listing:** a recorded member is never read.
- **The bundle's update:** retries are bounded.
- **The bundle path:** an archive is never read as a bundle, and old readers
  refuse the bundle. A format-3 client stops at format 4.
- **Pruning:** a tombstone waits for its file to be reaped. The 180-day cost is
  proved as a counterexample.
- **The folder store:** its coordinated check is the folder publisher's, and
  versions stop a file unless the caller merges them.
- **Other copies of a content file:** none is resolved but one taken in
  whole, one the copy at the path repeats, or the deleted copy. Devices that
  settle at once end with everything and stop writing.
- **Versions of the bundle:** merged and resolved, or the update stops; never
  dropped. The joined parts ignore which copy is current, and a later
  preference edit survives either way.
- **An empty bundle path:** a new library only when nothing earlier is there.
- **The Mac's migration:** every setting and ledger is carried, only
  bookkeeping is dropped, and it writes over an archive only at the revision
  it imported.

## Unreadable ledgers (20 October)

Both apps skip a personal deletion ledger they can't read rather than stop
syncing, and contribute their own records in its place. Core's version merge
and the migration follow. One consequence to keep in mind: `decode` ignores
`formatVersion`, and a ledger an old client can't read is replaced by that
client's own records. So a future ledger format must not be written while
older clients still sync, or they will overwrite it and its deletions with
them. Change the format only together with a bundle format that old clients
refuse.

## A server that lags after a write (20 October)

The first real move on the user's Synology failed with `tooManyAttempts`
though its bundle had landed. The Synology names no revision on PUT, and
answers the next reads with what it held before. `writeAndConfirm`'s two
read-backs both showed the old archive, so it threw `conflict`. `migrate`
took that for a refusal and retried at once, still read the archive at the
imported revision, wrote `.ifRevision` of it, and was refused for real by its
own bundle, three times over.

`LampSyncConditionalWrite.write(_:to:in:condition:patience:)` now says what
became of a write:
- `written(revision)`: read back as the bytes sent;
- `writtenUnconfirmed`: taken, not shown back within the patience allowed;
- `refused`: the write's own refusal.

While the server still names the revision being replaced, it asks by HEAD,
so a library-sized archive is never downloaded just to see it is still
there. `update`, `readOrClaim`, `migratePhoneLibrary` and
`LampSyncLibraryMigration.migrate` use it. A write the server took is never
retried. Unconfirmed, they throw `LampSyncConditionalWrite.Unconfirmed`: the
bundle is there, and the next pass reads it. A refused write is retried after
a wait. `Patience.standard` allows about seven and a half seconds to show a
write back, and waits 0.5 s, then 2 s, before retries. `StoreError` now
describes itself.

The Sync Now after that failed with `unversioned`. A read-only check of the
server minutes later found the bundle there, format 3, with a strong ETag
whether or not compression was offered, and no compression applied, so
neither the move nor the encoding was at fault. The Synology runs Apache,
which tags a file weak for the second after it changes, since it could
change again within that second. A read in that second, such as a pass
reading back what it just wrote, sees `W/"…"`. `read(from:)` now waits a
weak revision out within `patience`, and throws `unversioned` only if it
stays weak. The write's read-back already waits for a strong one.

The first pass after the move then reported HTTP 409 for workspace files.
A WebDAV PUT into a folder that isn't there fails with 409 and writes
nothing, and the per-file pass writes into folders no one has made yet: a
workspace, a new writing's attachments, a book's pictures. The old
compatibility publisher made folders first; the new writes didn't.
`LampWebDAVStorage.write` now makes the folders on a 409 and asks the same
PUT once more, under the same condition, for both apps.

## The pass engine moves into core (20 October)

The day's live bugs clustered in the layer each app wrote for itself, while
each fault in core's primitives was fixed once for both. So the pass engine
moved from the Mac into LampModuleKit, as it was at Mac `72d3d69`:
- `LampSyncBundlePass` and its `LampSyncPassLibrary` protocol;
- `LampSyncFileRecords`;
- `LampSyncLocalFile`, with `LampSyncLocalFiles`' `describe` and `locals`;
- `LampSyncLibraryLayout`.

Its tests moved with it, unchanged, and hold its order: claim before any
file, apply what the bundle carries before gathering, downloads and merges
before uploads, media before the modules that name it, one bundle update,
reaps after it, and a tombstone kept while its file is listed.

Each app keeps what is its own to answer:
- its enumeration, as an extension of `LampSyncLocalFiles`;
- its `LampSyncPassLibrary`;
- where it persists `LampSyncFileRecords`: the engine takes them `inout`;
- its settings participants;
- its version merge: `mergingVersion` is the caller's, since LampCore's
  `merge(version:)` is out of LampModuleKit's reach.

Then the phone's requirements went into the engine, each with a test:
- R2: `plannedKinds` says what a client syncs, while pruning still sees the
  whole listing;
- R3: `PrepareAgain`, thrown by `contributing` or `mergingVersion`, re-reads
  the bundle, calls `receiving` again, and retries within `attempts`;
- R4: `Outcome.written` is the bundle as written;
- R6: `patience` reaches every read and write;
- R9: `Gathered.savedAt` reaches the plan, so a collection saved after
  another device deleted it survives instead of being deleted;
- R10: `receiving` gets the whole snapshot, versions included;
- R11: uploads go through `LampSyncConditionalWrite.write(fileAt:…)`. A file
  the server names no revision for is confirmed by reading it back if it is a
  deck or `confirmByReading` says, and by its revision otherwise, never by a
  HEAD the server answers stale. One never shown back is reported, not
  recorded.

The pass order is in the model (`passTrace`). Eleven steps, always in one
order, a subset per pass. The table runs the engine for all 64 combinations
of work and compares the steps it logs. Swapping media and modules fails 24
of them.

## Format 4: writing renamed

Bundle format 4 renames writing in the per-file layout, to match what the apps
call it:

| Format 3 | Format 4 |
|---|---|
| `Devotionals/<id>.lamp` | `Writing/<id>.lamp` |
| `Devotionals/devotionals.lamp`, the writing collection | `Writing/writing.lamp` |
| `DevotionalMedia/<module>/<writing>/<file>` | `WritingMedia/<module>/<writing>/<file>` |
| `DevotionalMedia/devotionals/<writing>/<file>` | `WritingMedia/writing/<writing>/<file>` |
| `Workspaces/Devotionals/<workspace>/<path>`, the Mac's writing workspaces | `Workspaces/Writing/<workspace>/<path>` |

Nothing else moves. `LampSyncFolderLayout.formatFourPath(ofFormatThree:)` is
the one statement of the rename. The archive formats keep `Devotionals`, which
is `LampSyncContentKind.devotionals`' raw value; the per-file folder is its
`folder`.

A format-3 client finds format 4 newer and stops, and says to update. The
first format-4 client to read a format-3 bundle moves the library, inside
`LampSyncSettingsStore.read`, so every caller sees format 4:

1. It copies each member the rename moves to its new path, with every file at
   format 3's writing paths the manifest does not account for: a module or a
   writing's media no entry names, found by listing `Devotionals/` and walking
   `DevotionalMedia/`, and a copy put back after a deletion. It writes over a
   file at a new path only when it can tell it is a copy of what the old path
   no longer holds: its own, made before a format-3 device wrote again, or one
   a move cut short left, while the format-3 bundle it read still stands on a
   WebDAV server, so no device can have published there yet. A folder iCloud
   fills file by file can hold a newer copy before the bundle that moved the
   library, so there the move keeps what it did not write. Anything else, once the bundle has
   moved or beside iCloud versions, may be a format-4 device's and is kept
   (`formatFourCopy`). The collection is rewritten to say
   `writing` in `module_format`, `module_meta` and each entry, because the
   phone checks that a module's file name and the ID inside agree. A format-3
   iCloud version of the bundle has its files copied too.
2. It writes the bundle as format 4 under the revision it read, its manifest
   re-keyed: a renamed entry keeps its times, a member is recorded at the
   revision of its copy, a tombstone keeps no revision, so it deletes whatever
   copy turns up, and a copy put back after a deletion is adopted
   (`formatFourEntry`).
3. If another device wrote the bundle first, it reads again, and moves again
   if that is still format 3 (`formatFourMoveStep`). Where iCloud holds
   versions of the bundle no write lands, so the moved bundle is returned for
   the next `update` to write.

Nothing old is deleted. A member the move found no file for, as iCloud can
deliver a bundle before its files, is copied once its file reaches the old
path, and recorded at its revision by the next bundle write, after which no
read looks for it. A file a format-3 device uploaded after the move stays at
the old path; the device that wrote it holds it and publishes it once updated,
since a path it has no record of is compared by value
(`anUnknownFileIsAdopted`) — except a writing module the phone installed,
which it does not keep as a file, and which has to be installed again.

A writing module whose ID is already `writing` is not carried: its new path is
the collection's (`aModuleCalledWritingIsNotCarried`). It stays at its old
path. The phone keeps one module per ID whatever its kind, so it does not sync
while it holds a module called `writing` that is not the collection, and says
to remove it; the Mac keeps such a module to itself rather than publish it at
the collection's path.

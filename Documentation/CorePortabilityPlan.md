# Core off Apple platforms: Linux first

The plan for making `LampModuleKit`, `LampCore` and the `lamp-module` CLI
build and pass their tests off Apple platforms, as the base for a Windows
desktop app and an Android app with native UIs over the Swift core. Linux
comes first because it shares the open-source Foundation that Android and
Windows use. Linux passing is necessary, not sufficient.

Asked for by the owner on 2026-12-01. Planned by Fable (high) from a Linux
probe, and its load-bearing claims were checked against the code before
this was written. Nothing here is implemented yet.

## What the probe found

Core HEAD 2aa859e8, built on northtail (Pop!_OS 24.04 x86_64) under Podman,
Swift 6.4.3. The probe copy, its patches and logs are in
`~/lamp-linux-probe/` there. The repos were not touched.

- With probe-only patches, LampModuleKit, LampCore and the CLI compile and
  link, and 2,375 tests ran.
- 18 test files were set aside; they hold 362 tests, including all 100 of
  `LampSyncBundlePassTests`. So "12 fail" is a floor, not a result.
- All 74 Lean model-conformance tests pass on Linux, with Lean v4.34.0 in the
  image.
- The 12 failures:
  - 3 digest pins (the SQLite stamp, below);
  - 2 tests where a copy doesn't keep its modification date;
  - 3 deck listing cache tests and 1 filesystem trust test:
    `LampSyncIdentityTrust` answers nil off Darwin
    (`LampSyncIdentityTrust.swift:55-57`, `:101-103`), so every file is
    reread;
  - `-1e500`, which Linux `JSONSerialization` refuses at parse;
  - the probe's own image-size stub;
  - one 1-second time budget, missed by 5% in a Debug build.

### Corrections made while planning

- **Apple's `.zlib` is zlib at level 5, windowBits −15, memLevel 8, not the
  default level 6.** The probe used level 6 and matched only because, for
  that one personal-notes file, both levels give the same bytes. Checked on the Mac:
  `Package.swift` (3,447 bytes) deflates identically to Apple at level 5 and
  differently at 6. Fable matched level 5 against Apple on 12 files, from
  928 bytes to 186 MB.
- **The off-Darwin stubs already in HEAD fail open.**
  `LampSyncOpenFile.swift:143` and `:171` return `false` ("no attributes",
  "no fork"). The file's own rule at `:478-482` is that unknown counts as
  present.
- **The call sites are wider than the probe hit.**
  - Zlib through `NSData`: 18 code sites in 8 files.
  - `autoreleasepool`: in `CommentarySeriesCompiler` too.
  - Security scope: 12 start/stop pairs in 5 files (one pair in the series
    compiler covers two URLs).
  - JSON Boolean checks: 12 `CFBooleanGetTypeID` sites.

### Review

GPT-6.2-Astra (high) reviewed the plan read-only against core and both apps
on 2026-12-01. It found no P0, and approved freezing the SQLite stamp for
finished exports. Its findings, each checked against the code, are folded
into the items below:
- The pass-library check (item 11) would have failed a correct iPhone.
- The two rewriters need their own tests before the stamp reaches them
  (item 9). One of them, `LampWebDAVPersonalArchiveAdapter`, read its
  database back before closing it, so a WAL-mode input published stale
  rows. No app calls it in production, and every core writer sets
  `journal_mode = DELETE`, so it couldn't happen in practice. It was fixed
  anyway, apart from the port.
- The GRDB section's account of GRDB 7 needed correcting.
- Item 2 can't use a whole-package Linux build as its test.
- An uncoordinated folder store would weaken conditional writes (item 5).
- The file layer must keep Apple's public error (item 4).

Corrected counts: the pins hold three distinct compressed digests (two
personal-notes exports, one writing export), and the iPhone repeats
the published personal-notes one. Confirmed: level 5 matched Apple on all 536 Swift files
in `Sources` and `Tests`; the fail-open diagnosis; the install digest flow.

### The SQLite version stamp

A published `.lamp` is a VACUUMed SQLite file, deflated. Bytes 96–99 of its
header hold the version of the SQLite that last wrote it. The Linux export
matched the Mac's pinned digest exactly once Apple's 3054000 was written
there. Apart from those four bytes, the file is the same on both platforms.

Checked 2026-12-01: **this does not make the Mac and iPhone trade uploads.**
- After installing an editable collection, both apps record the digest of
  their own re-export, not of the file that arrived:
  - Mac: `LampSyncMacPassLibrary.swift:115-160`;
  - iPhone: `LibrarySyncPass.swift:1271-1315`;
  - core takes it in at `LampSyncBundlePass.swift:559-567`.
- The macOS 27 and iOS 27 SDKs both ship SQLite 3.54.0.

The remaining costs:
- A device whose SQLite changes, as at an OS update, republishes every
  editable collection once.
- The digest pins go red on any machine with another SQLite. That's core's
  `LampPersonalNotesFileTests.swift:73, 144` and
  `LampPersonalWritingFileTests.swift:59`, and the iPhone's
  `Lamp_BibleTests.swift:10083`.

## Seams

One rule throughout: **a portable implementation compiles on every platform,
and the `#if` chooses the caller.** The Mac suite can then test the portable
branch against Apple's wherever bytes or stored values are involved.

| Kind | Items |
|---|---|
| Conditional import only | CryptoKit or swift-crypto's `Crypto` (pinned `exact`); FoundationXML; FoundationNetworking; CoreGraphics guards. `import SQLite3` becomes `import GRDB` everywhere, since GRDB re-exports `CSQLite` (`GRDB/Export.swift:2-3`). |
| One core function, two bodies | deflate; JSON Boolean and float kinds; security scope; `autoreleasepool`; inline presentation intent; picture size and MIME type; the libc file layer |
| Injected value | the folder store's file coordination: `LampSyncDirectoryStore` already injects `conflictVersions` and `startDownloading` (`:76-94`), and the coordinator becomes the third. Not a fake `NSFileCoordinator`, and no production folder store off Apple until something serializes writers there (item 5). |
| Separate targets | `CLampZlib` (vendored zlib 1.3.1 with `Z_PREFIX`) and `LampDeflate` (its Swift wrapper), linked by LampModuleKit only off Apple; later, a bundled SQLite in a GRDB fork |

**Apple-only targets.** `LampPresentationUI` and `LampIntelligence` stay in
the manifest, and their files are wrapped in `#if canImport(SwiftUI)` and
`#if canImport(FoundationModels)`, so they compile to nothing elsewhere. A
host check in `Package.swift` would be wrong for Android, which is
cross-compiled from a Mac.

**zlib is vendored, not taken from the system.** Android ships Chromium's
zlib, some Linux distros ship zlib-ng, and Windows ships none. Byte parity
must not depend on which one is present.

**The libc file layer is one platform file** in LampModuleKit:
`LampSyncOpenFile`, `LampFileIdentity`, `LampSyncIdentityTrust` and
`LampFileLock`. It imports Darwin, Glibc, Musl, Android or WinSDK as found,
and keeps raw C types out of its signatures, so a Windows body can be
written against the same interface.

## Order

S is under about 150 changed lines, M is 150 to 600, and L is more, or
crosses repos. "Linux build" as a test means the northtail build fails
before the change and passes after it.

| # | Item | Size | Test that fails without it | Apple change |
|---|---|---|---|---|
| 1 | One deflate at level 5: `LampDeflate`, `LampZlib.compress/decompress(_:)`, the 18 call sites, non-Apple bodies for `LampZlib` | M | On the Mac, a test target linking `LampDeflate` directly: byte parity with `NSData` over a corpus (fails at level 6), and each decoding the other's frozen files | none |
| 2 | Check script and Containerfile in the repo; Apple-only targets and their test targets guarded (`LampPresentationUITests` imports SwiftUI and CoreGraphics unguarded); the import group; swift-crypto | M | A recorded failing Linux baseline whose import errors are gone, not a green build; fixed vectors for X25519, HKDF and ChaChaPoly, so a CryptoKit Mac and a swift-crypto device agree | none linked; both apps' `Package.resolved` gain swift-crypto |
| 3 | JSON kinds in one helper (`isBoolean`, `isFloatingPoint`) | S | A table through `JSONSerialization` on every platform (`true`, `1`, `1.0`, `1e0`, 2^63, `1.000000000000000001`); parse rejection of `-1e500` tested apart from a non-finite number handed to the validator | none |
| 4 | File layer: off Apple, attributes unknown (nil) and no filesystem trusted; "not a regular file" classified at `LampSyncOpenFile`'s boundary, with `LampFileIdentity(regularFileAt:)` still throwing `NSPOSIXErrorDomain`/`EFTYPE` on Apple; security scope and `autoreleasepool` as explicit two-body functions | M | Linux: attributes reported as not kept; `whyItWouldNotOpen` over a directory, fifo, socket and missing path | none |
| 5 | Folder store: coordination injected, and **no production folder store off Apple** unless writers are serialized there; Apple's date rules kept (an ordinary read and `readWithVersions` copy the current file, `copyOut` re-dates a detached conflict copy for sweeping) | M | `aReadKeepsTheFilesModificationDate`, `aCopyReadThroughWithIsNotSwept`; if a store is offered off Apple, two competing conditional writers, one of which must fail | none |
| 6 | Inline intent under Foundation's names and raw values, off Apple only | S–M | `LampBookTextGraphemeTests` and `LampProseTests` pass on Linux | none |
| 7 | Picture size and MIME type: a Swift header reader and an extension table | M | `picturesComeInWithTheirWriting…` on Linux, with height and MIME type asserted beside width; Mac parity against ImageIO and `UTType` | none |
| 8 | The 18 set-aside files brought back, `LampSyncBundlePassTests` first; Darwin-only cases guarded one by one, with a reason; a ratchet of totals **and named tests** | M | The check fails if fewer tests run than the recorded floor, a named test disappears, or an unlisted whole-file guard appears | none |
| 9 | The SQLite stamp, frozen at 3054000 (**decided by the owner 2026-12-03**, built after item 1). Finished SQLite exports only; existing synced files and records untouched | S | The three pins on Linux; the stamping function on a 3050004 header; the format-four move retried across writer versions; the oldest shipped iPhone importer reads a stamped file | deliberate (below) |
| 10 | Last reds: each platform's trust answer stated in its tests; the deck cache takes the trust as a parameter; the time budget | S | each named test | none |
| 11 | Two behavioural checks core ships, run against the Mac's and iPhone's real pass libraries: an unchanged editable install uploads nothing on the next pass, and an edit made during a pass, or a pending publication, still reaches the other device | M | each, with the other half of the contract broken | none |
| 12 | When an Android or Windows app is real: GRDB 7 in core and both apps, then a SQLite core builds, linked without forking GRDB if the build setup holds (see SQLite and GRDB), proven on Linux | L | The check passes with the system SQLite removed from the image | the GRDB major version; a dependency URL only if a fork is needed |
| 13 | Windows file layer, then Android specifics | L each | separate plans | none |

**First item: one deflate, at level 5.** It corrects the probe's one wrong
assumption, and it can be proved on the Mac today without a Linux build. It
changes no Apple byte. It also puts every compress site behind the function
the stamp decision attaches to.

`LampZlib`'s three behaviours on short input are kept, not unified: a full
decompression of truncated input fails; a bounded prefix read may stop
early; the probe for a stream's start never throws and accepts incomplete
input. `SwordModule.swift:279` strips a zlib header and leaves the trailer,
so a reader that insists on consuming every byte would break it.

Done when the parity test fails at level 6 and passes at 5, and the Mac suite
is green with the pins unchanged.

**Item 1 done, 2026-12-04.** At level 5 the parity and pin tests pass, and
at level 6 they fail on the text, database and mixed inputs, the streamed
encoder and the digest pin. The core suite is green with the digest pins
unchanged, and the Mac app builds Debug against it. The off-Apple branch of
`LampZlib` was also type-checked and run on the Mac from a copy with the
`#if` flipped, and matched NSData's bytes. Codex took five rounds: a
`z_errmsg` a stock static zlib also defines, a 32-bit trap, and twice the
same class, packed bytes that depend on how the input is split, all fixed;
then the prefix read below, kept as it is, and a test fixture that could go
silently empty, fixed in the decoder tests and, in the fifth round, the
encoder test, the only finding left. Found on the way:

- The prefix read, like the start probe, can give bytes where Apple's
  decoder refuses: Apple's will not decode the last symbol before a cut, so
  a SWORD block cut just short of its terminator, read at its whole
  declared size, fails on Apple and passes off it. Kept: zlib gives only
  bytes it has decoded, so what passes is the block's true text, all of it.
  Making it fail as Apple's does was tried. It needs a stream end whenever
  a read is filled from the last of the input, and that refused reads
  Apple's decoder gives, such as 594 bytes of a 604-byte stream missing its
  last byte. Matching Apple exactly would mean following zlib's symbol
  boundaries. The test holds the contract instead: wherever Apple gives
  bytes, the same; wherever ours does, the true ones.

- zlib's bytes are not independent of how its input arrives, even at
  level 5: a first piece of 65,535 bytes followed by the rest packed a
  match at the farthest distance differently from Apple's. So LampDeflate
  takes its input whole, as Apple's encoder does, and the off-Apple
  `compress(fileAt:to:)` maps the file instead of reading it in chunks.
  Input over 4 GiB still reaches zlib in pieces, since zlib takes at most
  that much per call; such a file might pack to bytes other than Apple's
  and be republished once. That is left as it is: published files are far
  smaller (the bundled module set is 130 MB packed), and the cost is one
  republish, not a loss.

- 11 sites called NSData's zlib directly; the other 7 of the 18 already
  went through `LampZlib`.
- The start probe can give more bytes than Apple's decoder from a cut
  stream, since Apple's holds back its last decoded bytes. Its one caller,
  `LampSyncSettingsStore.entryPaths(inStart:)`, only settles sooner. The
  test asserts "Apple's bytes, then perhaps more"; for a whole stream, the
  same.
- `zutil.c` needs `gzguts.h`, so it is vendored too. `Z_SOLO` would drop
  zlib's default allocator.
- Swift Build quirks: `LampModuleKitTests` must list `LampDeflate` before
  `LampModuleKit`, or the Mac test build neither builds nor links it. And
  Xcode compiles `CLampZlib` for the Mac app and links it into the Debug
  dylib despite the off-Apple condition, while `LampDeflate` is not
  linked. The symbols are prefixed and unused, so nothing changes at run
  time; a Release executable should dead-strip them (not checked). It adds
  23 zlib warnings to the Mac build log.

## The SQLite stamp: frozen at 3054000

Decided by the owner on 2026-12-03: freeze the stamp at 3054000, built right
after item 1, whose single deflate function is where it goes. The owner asked
whether this rules out changing it later. It doesn't: another value, or the
real version again, costs every device one republish of each editable
collection and new values in the digest pins, the same as an OS update's
SQLite change costs today, once. Bundling SQLite on Apple later works
alongside it.

The options as they were weighed:

| Option | One-time cost | Ongoing |
|---|---|---|
| Leave it, and make the pins ignore those bytes | none | Every OS SQLite change republishes each collection once; non-Apple files always differ by 4 bytes |
| **Freeze at 3054000 (recommended)** | None on macOS 27 or iOS 27, and the pins stay as they are. A device on another SQLite republishes once when it takes the new app | none, while SQLite's page output stays stable |
| A new constant | Every user republishes once; four pins change | none |
| Bundle SQLite on Apple too | App size, and a GRDB build change in both apps | none |

Details of the recommendation:
- Write 3054000 into bytes 96–99 in one core function that also deflates and
  does the round-trip check. Use it at `LampPersonalFile.archive`,
  `LampModuleCompiler`'s write and `LampLibrary.highlightsArchive`, and at
  the two rewriters (`LampSyncFormatFourMove`, `LampWebDAVCompatibility`)
  once their tests confirm it.
  The rewriters get their own tests first: the format-four move decides
  whether to keep or replace a destination by comparing compressed digests
  (`LampSyncFormatFourMove.swift:191-204`), and its tests check names and
  titles, which would stay green if stamping changed that decision.
- Stamp only finished SQLite exports, after the connection is closed.
  Existing synced files and records stay as they are; settings bundles and
  library archives are JSON and stay out.
- Leave bytes 92–95 and 24–27 alone. Reader compatibility lives in bytes
  18–19; nothing in the three repos reads 96–99. Astra changed those bytes
  on a 4.4 MB fixture and reopened it with SQLite 3.48.0: schema intact,
  `integrity_check` ok. Freezing them gives up which SQLite last wrote the
  file, as shown by `.dbinfo`.
- Shipped iPhones keep their own writer. Nothing loops, because both apps
  record their own export's digest. The compressed bytes, and so the
  digest, change throughout, not in four places: a republish happens
  wherever a fresh export's digest changes.
- Residual risk: byte parity across SQLite versions is observed on three
  fixtures, not guaranteed. If a later SQLite changes what `VACUUM` or
  `ANALYZE` writes, bundling SQLite on Apple is the answer.

**Item 9 done, 2026-12-04** (record 0156; 0155 is item 1's, written with
it). `LampPublishedSQLite` stamps, packs and checks a finished SQLite
export, from memory or from a closed file. It is used at the five sites
above and at two more that pack a SQLite file someone else reads: the
media-carrying module export (`LampModuleMediaExport`) and the stripped
module an import stores (`LampLibrary`), which the phone strips by the same
steps. The format-four move's decision got its tests first, run on the
unchanged move: a copy carrying the published writer version is kept, and
one from another SQLite, while the format-3 bundle stands as read, is
replaced by a stamped copy. Both pass before and after, so stamping did not
change the decision.

This Mac's SQLite is 3054000, and SQLite rewrites bytes 96–99 on every
commit, so on the Mac the stamp changes nothing at any site, and only the
stamping function's own tests can fail without it (checked by mutation).
The sites are proven by the digest pins on Linux once item 2's check runs
there. The plan's other check, the oldest shipped iPhone importer reading
a stamped file, rests on SQLite reading only bytes 18–19 for compatibility,
and on Astra's reopen with 3.48.0; it was not run against a shipped
iPhone build.

Codex took four rounds. The first three were each fixed:

- Database-sized copies and second in-memory unpacks, on the format-four
  move, on stamping a mapped copy, and on the WebDAV rewrite. Both packers
  now stamp the closed file where it lies, a file already stamped is not
  copied, and file-to-file packing checks a streamed unpack itself.
- An import's stripped module, which was installed unchecked.
- A full disk during the move, which read as a damaged collection.
- A destination that is the source by another name.

The fourth left one finding, kept as it is. The identity check runs on
paths before `LampZlib.compress(fileAt:to:)` opens them, so a process that
swapped the destination for a link to the source in between could have the
source overwritten. Every caller packs to a fresh UUID-named file in its
own scratch folder, so only a process already writing into that folder
could do it. The same race was in `compress(fileAt:to:)` for every caller
before this change, and closing it means rewriting that Apple body to
compare open descriptors.

## SQLite and GRDB

- **Linux now:** GRDB 6.29.3 unchanged, linking a SQLite that the image
  builds with `SQLITE_ENABLE_SNAPSHOT`, FTS5 and `COLUMN_METADATA`.
  GRDB 6.29.3 compiles its WAL-snapshot code whenever SQLite isn't a custom
  build (`WALSnapshot.swift:2`), and an ordinary SwiftPM build references
  the snapshot symbols on Linux. Core never uses snapshots: it uses
  `DatabaseQueue`, never a pool, and its two rewriters
  (`LampSyncFormatFourMove`, `LampWebDAVCompatibility`) call SQLite's C API
  directly.
- **Android and Windows:** 6.29.3 doesn't serve there as it is. In order:
  1. **Don't fork now.** Linux needs no fork; the image builds its own
     SQLite.
  2. **When an Android or Windows app becomes real, move core and both apps
     to GRDB 7 first.** It carries Android and Windows adjustments, which
     removes most of the source patches a 6.29.3 fork would need. What it
     doesn't do, from the review's reading of upstream (not rechecked
     here): 7.9 only adds a switch to disable snapshots, and 7.10 disables
     them automatically on Linux alone, so Android and Windows still need
     a SQLite with the snapshot API or the switch set. The migration:
     - Swift 6.1 tools;
     - GRDB's C module is renamed `GRDBSQLite`, so the raw-C imports in the
       rewriters change;
     - the iPhone project pins GRDB "up to next major" from 6.24.1
       (`project.pbxproj:1505-1506`), which excludes 7 until it's changed.
  3. **Then try the no-fork route.** Build SQLite (a pinned amalgamation,
     fixed flags) for each target ABI, and put its headers and library where
     GRDB's system-library lookup finds them: the build machine, or the
     Android SDK's sysroot. GRDB stays upstream. The cost is build setup
     outside `Package.swift`, and each app ships the SQLite library itself.
     Proven in the installed app on each platform, not by a Linux image:
     check `sqlite_source_id()`, the compile options, and an FTS5 query.
  4. **Fall back to a fork only if that setup proves fragile**, and never
     change GRDB's Swift code in it. The fork still has to carry the
     amalgamation, its headers, GRDB's shim and module map, and per-target
     linking; "one manifest edit to re-apply" is the goal to demonstrate,
     not a given. Upstream's documented manifest-fork instructions are for
     SQLCipher, and its custom-SQLite guide excludes SwiftPM, so there's no
     upstream recipe to follow.
- **One constraint on any fork.** SwiftPM can't give the Apple apps upstream
  GRDB and other platforms the fork, since both provide a module named
  `GRDB`. Every platform would use the fork, Apple linking the system SQLite
  exactly as today.
- The owner asked whether a fork makes later upgrades harder (2026-12-01).
  This ordering is the answer: a fork only if needed, and only of the
  manifest.

## Linux as a standing check

- `Scripts/linux/Containerfile` and `Scripts/linux/check.sh`, with the Swift
  image pinned by version and digest and Lean read from `lean-toolchain`.
- It runs `git archive` of a sha on northtail, builds and tests under Podman,
  and reports tests run, failures and the ratchet.
- It ships the Mac and iPhone checkouts too, at recorded revisions. Without
  them the sibling coverage checks skip silently:
  `SyncVerificationCoverageTests.swift:142` filters on them and `:260`
  returns early when either is absent.
- Not a gate for Apple commits. Run it by hand until item 10, then on a timer
  on northtail against new `origin/main` commits. Gate only changes to
  `Package.swift` or the seam files until a non-Apple client ships.
- northtail can't check Windows, which needs a Windows runner.

## Where Windows and Android need more than Linux

**Windows**
- File identity: ucrt's `stat` gives an `st_ino` of 0 (from memory, not
  checked here), so identity needs `GetFileInformationByHandleEx`. There's
  no `fstatat`, `flock` or `fstatfs`.
- Open files can't be replaced or deleted. That affects installs over an open
  database, mapped reads, and temporary databases removed while open, and
  the two POSIX `rename` replacements in `LampLibrary.swift` (`:5401`,
  `:5494`). Test replacement with a live SQLite reader.
- The Lean harness launches a host `elan`, and the coverage test calls POSIX
  `fnmatch`.
- Reserved names, illegal characters and length limits mean a path another
  device published may not be holdable here. That's a sync decision and
  needs the Lean model.
- `url.path` appears 412 times and needs an audit; symlink tests need
  privileges; alternate data streams stand where xattrs do; fixtures need
  `-text` in `.gitattributes`.

**Android**
- `import Android`; 64-bit ABIs only.
- `TMPDIR`, the library root and the resource root come from the host app.
- A picked folder is a content URI, so WebDAV only at first.
- curl's certificate trust needs settling for a self-signed server.
- `security.selinux` is on every file, and the xattr rule must allow it.

**Both:** a third-party sync folder writes conflict copies as sibling files,
which the plan would adopt (`anUnknownFileIsAdopted`). Don't offer the
folder provider off Apple until that's decided.

## Decision records

Under the bar in force since 2026-12-03 (record 0153: hard to reverse,
surprising without context, a real trade-off), most items need none: the
seams, the JSON helper, the inline-intent and picture readers, the Linux
check and the pass-library checks are each visible in the code and cheap to
change. Four meet it, each a paragraph, numbered from origin as it lands:

- **A published file is deflated at zlib level 5, by Apple's encoder or by a
  zlib core carries.** Published bytes depend on it, level 5 is not zlib's
  default, and a system zlib was rejected because Android's and some
  distributions' zlib can encode differently.
- **A published SQLite file carries a fixed version stamp** (decided
  2026-12-03; written in the commit that builds item 9, since a record
  says why the code does what it does). It gives up the writer's provenance to keep
  digests stable across SQLite versions.
- **Off Apple, a file's attributes are unknown and no filesystem's identity
  is trusted.** Sync then rereads and keeps files it could otherwise skip or
  delete. It replaces the parts of records 0007 and 0012 that assume Darwin,
  which are deleted with their citations moved, as 0153 asks.
- **Off Apple, core links a SQLite it builds, under GRDB 7, forking GRDB only
  if the build setup proves fragile.** A dependency choice both apps carry,
  with the fork's upgrade cost weighed.

## Not verified

- GRDB 6.29.3 on Android or Windows (read, not built).
- Why each set-aside test file fails.
- That `FileManager.setAttributes` sets a modification date on Linux
  Foundation.
- Windows `stat` details, given from memory.

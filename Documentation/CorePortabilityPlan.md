# Core off Apple platforms: Linux first

The plan for making `LampModuleKit`, `LampCore` and the `lamp-module` CLI
build and pass their tests off Apple platforms, as the base for a Windows
desktop app and an Android app with native UIs over the Swift core. Linux
comes first because it shares the open-source Foundation that Android and
Windows use. Linux passing is necessary, not sufficient.

Asked for by the owner on 2026-12-01. A probe of core on northtail (Pop!_OS
x86_64, Podman, Swift 6.4.3) found that, with probe-only patches, core
compiles and 2,375 tests run, with 18 test files (362 tests) set aside. The
probe copy and its logs are in `~/lamp-linux-probe/` there.

## Seams

One rule throughout: **a portable implementation compiles on every platform,
and the `#if` chooses the caller.** The Mac suite can then test the portable
branch against Apple's wherever bytes or stored values are involved.

| Kind | Items |
|---|---|
| Conditional import only | done (item 2) |
| One core function, two bodies | JSON Boolean and float kinds; security scope; `autoreleasepool`; inline presentation intent; picture size and MIME type; the libc file layer |
| Injected value | the folder store's file coordination: `LampSyncDirectoryStore` already injects `conflictVersions` and `startDownloading` (`:76-94`), and the coordinator becomes the third. Not a fake `NSFileCoordinator`, and no production folder store off Apple until something serializes writers there (item 5). |
| Separate targets | `CLampZlib` and `LampDeflate` (done); later, a SQLite core builds (item 12) |

**The libc file layer is one platform file** in LampModuleKit:
`LampSyncOpenFile`, `LampFileIdentity`, `LampSyncIdentityTrust`,
`LampFileLock` and `LampExclusivePlacement`. It imports Darwin, Glibc, Musl,
Android or WinSDK as found, and keeps raw C types out of its signatures, so
a Windows body can be written against the same interface.

## Done

- **1. One deflate at zlib level 5** (record 0155). Apple's `.zlib` is
  level 5, not zlib's default 6. zlib's bytes depend on how its input
  arrives, so `LampDeflate` takes input whole.
- **2. The Linux check, import guards and swift-crypto.**
  - The Linux build now stops at items 3 and 4, not at a missing module.
  - Until it compiles past LampModuleKit, `PlatformImportTests` checks
    imports on the Mac.
  - `LampRemoteCryptoVectorTests` holds swift-crypto to CryptoKit's bytes.
  - swift-crypto 5.2.0 needs Swift tools 6.2, though core's manifest says
    6.0.
- **9. Published SQLite files say 3054000** (record 0156). This Mac's SQLite
  already writes that, so the stamp is a no-op here. The Linux digest pins
  are its proof at each site.

## Order

S is under about 150 changed lines, M is 150 to 600, and L is more, or
crosses repos. "Linux build" as a test means the northtail build fails
before the change and passes after it.

| # | Item | Size | Test that fails without it | Apple change |
|---|---|---|---|---|
| 3 | JSON kinds in one helper (`isBoolean`, `isFloatingPoint`), replacing the 12 `CFBooleanGetTypeID` sites | S | A table through `JSONSerialization` on every platform (`true`, `1`, `1.0`, `1e0`, 2^63, `1.000000000000000001`); parse rejection of `-1e500`, which Linux refuses, tested apart from a non-finite number handed to the validator | none |
| 4 | File layer: off Apple, attributes unknown (nil) and no filesystem trusted; "not a regular file" classified at `LampSyncOpenFile`'s boundary, with `LampFileIdentity(regularFileAt:)` still throwing `NSPOSIXErrorDomain`/`EFTYPE` on Apple; exclusive placement through `renameat2(RENAME_NOREPLACE)` off Apple; security scope (12 start/stop pairs in 5 files) and `autoreleasepool` (with `CommentarySeriesCompiler`'s) as explicit two-body functions | M | Linux: attributes reported as not kept; `whyItWouldNotOpen` over a directory, fifo, socket and missing path | none |
| 5 | Folder store: coordination injected, and **no production folder store off Apple** unless writers are serialized there; Apple's date rules kept (an ordinary read and `readWithVersions` copy the current file, `copyOut` re-dates a detached conflict copy for sweeping) | M | `aReadKeepsTheFilesModificationDate`, `aCopyReadThroughWithIsNotSwept`; if a store is offered off Apple, two competing conditional writers, one of which must fail | none |
| 6 | Inline intent under Foundation's names and raw values, off Apple only | S–M | `LampBookTextGraphemeTests` and `LampProseTests` pass on Linux | none |
| 7 | Picture size and MIME type: a Swift header reader and an extension table | M | `picturesComeInWithTheirWriting…` on Linux, with height and MIME type asserted beside width; Mac parity against ImageIO and `UTType` | none |
| 8 | The 18 set-aside files brought back, `LampSyncBundlePassTests` first; Darwin-only cases guarded one by one, with a reason; a ratchet of totals **and named tests** in `check.sh` | M | The check fails if fewer tests run than the recorded floor, a named test disappears, or an unlisted whole-file guard appears | none |
| 10 | Last reds: each platform's trust answer stated in its tests; the deck cache takes the trust as a parameter; the 1-second time budget a Debug build misses | S | each named test | none |
| 11 | Two behavioural checks core ships, run against the Mac's and iPhone's real pass libraries: an unchanged editable install uploads nothing on the next pass, and an edit made during a pass, or a pending publication, still reaches the other device | M | each, with the other half of the contract broken | none |
| 12 | When an Android or Windows app is real: GRDB 7 in core and both apps, then a SQLite core builds, linked without forking GRDB if the build setup holds (see SQLite and GRDB), proven on Linux | L | The check passes with the system SQLite removed from the image | the GRDB major version; a dependency URL only if a fork is needed |
| 13 | Windows file layer, then Android specifics | L each | separate plans | none |

Facts the items rest on:
- **The off-Darwin stubs fail open** (item 4). `LampSyncOpenFile.swift:143`
  and `:171` return `false` ("no attributes", "no fork"); the file's own
  rule at `:478-482` is that unknown counts as present.
- **The probe's Linux failures** (items 4, 5 and 10): copies don't keep
  their modification date; `LampSyncIdentityTrust` answers nil off Darwin
  (`:55-57`, `:101-103`), so three deck listing cache tests and one trust
  test reread every file.
- **The pass-library check** (item 11) must not fail a correct iPhone: both
  apps record the digest of their own re-export after an install (Mac
  `LampSyncMacPassLibrary.swift:115-160`, iPhone
  `LibrarySyncPass.swift:1271-1315`, core
  `LampSyncBundlePass.swift:559-567`).

## SQLite and GRDB

- **Linux now:** GRDB 6.29.3 unchanged, linking the SQLite the image builds
  with `SQLITE_ENABLE_SNAPSHOT`, FTS5 and `COLUMN_METADATA`. GRDB 6.29.3
  compiles its WAL-snapshot code whenever SQLite isn't a custom build
  (`WALSnapshot.swift:2`). Core never uses snapshots: it uses
  `DatabaseQueue`, never a pool.
- **Android and Windows**, in order:
  1. **Don't fork now.** Linux needs no fork.
  2. **When an Android or Windows app becomes real, move core and both apps
     to GRDB 7 first.** It carries Android and Windows adjustments. 7.9 only
     adds a switch to disable snapshots, and 7.10 disables them
     automatically on Linux alone (from a review's reading of upstream, not
     rechecked), so Android and Windows still need a SQLite with the
     snapshot API or the switch set. The migration:
     - Swift 6.1 tools;
     - GRDB's C module is renamed `GRDBSQLite`, so the raw-C use in
       `LampSyncFormatFourMove` and `LampWebDAVCompatibility` changes;
     - the iPhone project pins GRDB "up to next major" from 6.24.1
       (`project.pbxproj:1505-1506`), which excludes 7 until changed.
  3. **Then try the no-fork route.** Build SQLite (a pinned amalgamation,
     fixed flags) for each target ABI, and put its headers and library where
     GRDB's system-library lookup finds them. GRDB stays upstream; each app
     ships the SQLite library itself. Proven in the installed app on each
     platform: `sqlite_source_id()`, the compile options, and an FTS5 query.
  4. **Fork only if that setup proves fragile**, and never GRDB's Swift
     code. A fork carries the amalgamation, its headers, GRDB's shim and
     module map, and per-target linking. Upstream has no SwiftPM recipe for
     this.
- **One constraint on any fork.** SwiftPM can't give the Apple apps upstream
  GRDB and other platforms the fork, since both provide a module named
  `GRDB`. Every platform would use the fork, Apple linking the system SQLite
  as today. The owner asked (2026-12-01) whether a fork makes upgrades
  harder: hence a fork only if needed, and only of the manifest.
- The SQLite stamp's residual risk: byte parity across SQLite versions is
  observed, not guaranteed. If a later SQLite changes what `VACUUM` writes,
  bundling SQLite on Apple is the answer.

## Linux as a standing check

- `Scripts/linux/check.sh [--build-only] [<revision>]` ships core and both
  apps to northtail and builds and tests there. Without the apps the
  sibling coverage checks would skip silently.
- Still to do: the ratchet (item 8), then a timer on northtail against new
  `origin/main` commits once item 10 lands. Not a gate for Apple commits;
  gate only changes to `Package.swift` or the seam files until a non-Apple
  client ships.
- northtail can't check Windows, which needs a Windows runner.

## Where Windows and Android need more than Linux

**Windows**
- File identity: ucrt's `stat` gives an `st_ino` of 0 (from memory, not
  checked), so identity needs `GetFileInformationByHandleEx`. There's no
  `fstatat`, `flock` or `fstatfs`.
- Open files can't be replaced or deleted. That affects installs over an open
  database, mapped reads, temporary databases removed while open, and the
  two POSIX `rename` replacements in `LampLibrary.swift`. Test replacement
  with a live SQLite reader.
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

## Decision records still to write

Under record 0153's bar, two more, each a paragraph, numbered from origin as
it lands:

- **Off Apple, a file's attributes are unknown and no filesystem's identity
  is trusted** (item 4). Sync then rereads and keeps files it could
  otherwise skip or delete. It replaces the parts of records 0007 and 0012
  that assume Darwin.
- **Off Apple, core links a SQLite it builds, under GRDB 7, forking GRDB only
  if the build setup proves fragile** (item 12).

## Not verified

- GRDB 6.29.3 on Android or Windows (read, not built).
- Why each set-aside test file fails.
- That `FileManager.setAttributes` sets a modification date on Linux
  Foundation.
- Windows `stat` details, given from memory.

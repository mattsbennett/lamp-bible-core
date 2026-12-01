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
  that one notes file, both levels give the same bytes. Checked on the Mac:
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
  - Security scope: 15 pairs in 5 files.
  - JSON Boolean checks: about 12 sites.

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
| Injected value | the folder store's file coordination: `LampSyncDirectoryStore` already injects `conflictVersions` and `startDownloading` (`:76-94`), and the coordinator becomes the third. Not a fake `NSFileCoordinator`. |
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
| 1 | One deflate at level 5: `LampDeflate`, `LampZlib.compress/decompress(_:)`, the 18 call sites, streaming bodies for `LampZlib` | M | Mac parity against `NSData` over a corpus; fails at level 6 | none |
| 2 | Check script and Containerfile in the repo; Apple-only targets guarded; the import group; swift-crypto | M | Linux build; fixed vectors for X25519, HKDF and ChaChaPoly, so a CryptoKit Mac and a swift-crypto device agree | none linked; both apps' `Package.resolved` gain swift-crypto |
| 3 | JSON kinds in one helper (`isBoolean`, `isFloatingPoint`) | S | A table through `JSONSerialization` on every platform (`true`, `1`, `1.0`, `1e0`, 2^63, `1.000000000000000001`) | none |
| 4 | File layer: a typed "not a regular file" error in place of `EFTYPE`; attributes unknown (nil) off Apple; no filesystem trusted off Apple | M | Linux: attributes reported as not kept; `whyItWouldNotOpen` over a directory, fifo, socket and missing path | the thrown error's type only |
| 5 | Folder store: coordination injected; a read's copy dated by the store | M | `aReadKeepsTheFilesModificationDate`, `aCopyReadThroughWithIsNotSwept` | none |
| 6 | Inline intent under Foundation's names and raw values, off Apple only | S–M | `LampBookTextGraphemeTests` and `LampProseTests` pass on Linux | none |
| 7 | Picture size and MIME type: a Swift header reader and an extension table | M | `picturesComeInWithTheirWriting…` on Linux; Mac parity against ImageIO and `UTType` | none |
| 8 | The 18 set-aside files brought back, `LampSyncBundlePassTests` first; Darwin-only cases guarded one by one, with a reason; a ratchet | M | The check fails if fewer tests run than the recorded floor, or an unlisted whole-file guard appears | none |
| 9 | The SQLite stamp: **owner's decision** | S | The three pins on Linux; the stamping function on a 3050004 header | deliberate (below) |
| 10 | Last reds: each platform's trust answer stated in its tests; the deck cache takes the trust as a parameter; the time budget | S | each named test | none |
| 11 | A pass-library check that core ships | M | A library that returns nil for an editable collection fails it | none |
| 12 | When an Android or Windows app is real: GRDB 7 in core and both apps, then a SQLite core builds, linked without forking GRDB if the build setup holds (see SQLite and GRDB), proven on Linux | L | The check passes with the system SQLite removed from the image | the GRDB major version; a dependency URL only if a fork is needed |
| 13 | Windows file layer, then Android specifics | L each | separate plans | none |

**First item: one deflate, at level 5.** It corrects the probe's one wrong
assumption, and it can be proved on the Mac today without a Linux build. It
changes no Apple byte. It also puts every compress site behind the function
the stamp decision attaches to.

Done when the parity test fails at level 6 and passes at 5, and the Mac suite
is green with the pins unchanged.

## The SQLite stamp: decision owed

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
- Leave bytes 92–95 and 24–27 alone.
- Shipped iPhones keep their own writer. Nothing loops, because both apps
  record their own export's digest.
- Residual risk: byte parity across SQLite versions is observed on three
  fixtures, not guaranteed. If a later SQLite changes what `VACUUM` or
  `ANALYZE` writes, bundling SQLite on Apple is the answer.

## SQLite and GRDB

- **Linux now:** GRDB 6.29.3 unchanged, linking a SQLite that the image
  builds with `SQLITE_ENABLE_SNAPSHOT`, FTS5 and `COLUMN_METADATA`.
  GRDB 6.29.3 compiles its WAL-snapshot code whenever SQLite isn't a custom
  build (`WALSnapshot.swift:2`). Core never uses it: it opens databases only
  through `DatabaseQueue`.
- **Android and Windows:** 6.29.3 doesn't serve there as it is. In order:
  1. **Don't fork now.** Linux needs no fork; the image builds its own
     SQLite.
  2. **When an Android or Windows app becomes real, move core and both apps
     to GRDB 7 first.** GRDB 7.9 and later fix the snapshot problem and,
     from 7.10, carry Android and Windows adjustments, which removes most
     of the patches a 6.29.3 fork would need. GRDB 7 needs Swift 6.1 tools.
     It's a major-version migration in core and both apps, taken for the
     port.
  3. **Then try the no-fork route.** Build SQLite (a pinned amalgamation,
     fixed flags) per platform, and put it where GRDB's system-library
     lookup finds it: the build machine, or the Android SDK's sysroot. GRDB
     stays upstream. The cost is build setup outside `Package.swift`, and
     each app ships the SQLite library itself.
  4. **Fall back to a fork only if that setup proves fragile**, and keep it
     to the manifest: SQLite as a C target holding the amalgamation off
     Apple, and the SDK with `-lsqlite3` on Apple, as today. Never change
     GRDB's Swift code in a fork. An upgrade then means re-applying one
     manifest edit. Upstream GRDB 7 still declares SQLite a system library,
     and its documented route to a bundled SQLite is this same fork.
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
  database, mapped reads, and temporary databases removed while open.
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

Number each as it lands. 0113 is taken; the next free one was 0114 on
2026-12-01.

- Core's headless targets build off Apple platforms, and its Apple-only
  targets compile to nothing there
- A published file is deflated at zlib level 5, by Apple's encoder or by a
  zlib core carries
- A published SQLite file carries a fixed version stamp (Proposed until the
  owner decides)
- A JSON Boolean is told from a number in one place
- Off Apple, a file's attributes are unknown and no filesystem's identity is
  trusted (amends 0007 and 0012)
- The folder store runs uncoordinated where there is no file coordinator,
  and dates a read's copy itself
- Core's text carries inline intent under Foundation's name where Foundation
  has none
- A picture's size and type are read by core where ImageIO is absent
- Linux is checked on northtail and does not gate an Apple commit
- A client's pass library is held to its own export's digest by a check core
  ships
- Off Apple, core links a SQLite it builds, under GRDB 7, forking GRDB's
  manifest only if the build setup proves fragile (Proposed)

## Not verified

- GRDB 6.29.3 on Android or Windows (read, not built).
- Why each set-aside test file fails.
- That `FileManager.setAttributes` sets a modification date on Linux
  Foundation.
- Windows `stat` details, given from memory.

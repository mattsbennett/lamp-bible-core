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
| One core function, two bodies | done (items 6 and 7) |
| Injected value | done (item 5) |
| Separate targets | `CLampZlib` and `LampDeflate` (done); later, a SQLite core builds (item 12) |

**The file layer's platform calls are in one file**, `LampPlatformFile`,
behind signatures with no C types, so a Windows body (item 13) is written
against the same interface. The POSIX calls around them (`open`, `fstat`,
`flock`) stay where they are, as Darwin, Glibc, Musl and Android share them.

## Done

- **1. One deflate at zlib level 5** (record 0155). Apple's `.zlib` is
  level 5, not zlib's default 6. zlib's bytes depend on how its input
  arrives, so `LampDeflate` takes input whole.
- **2. The Linux check, import guards and swift-crypto.**
  - Until it compiles past LampModuleKit, `PlatformImportTests` checks
    imports on the Mac.
  - `LampRemoteCryptoVectorTests` holds swift-crypto to CryptoKit's bytes.
  - swift-crypto 5.2.0 needs Swift tools 6.2, though core's manifest says
    6.0.
- **3. JSON kinds in `LampJSONNumber`.** Linux's Foundation keeps more
  numbers as exact decimals than Apple's does, and converts them to Double
  with error. So bounds compare decimals exactly, and a phone integer asks
  `JSONDecoder`.
- **4. The file layer** (record 0159). Off Apple, attributes are unknown and
  no filesystem is trusted; placement never replaces, through `renameat2`
  found at run time, since Glibc's module doesn't declare it. Security scope
  and the autorelease pool are `LampSecurityScope` and `withAutoreleasePool`.
  A media import is undone only over the bytes it placed, since Linux
  reuses inodes.
- **5. The folder store's coordination is injected**, and only Apple builds
  a store: off Apple nothing keeps another writer out between a
  conditional write's comparison and its write. The folder capture
  (`LampSyncFolderPublisher.capture`), which fetches and checks iCloud's
  files, is Apple's too. Tests build both there, uncoordinated. A copy
  read off Apple is given its file's date, which Linux's Foundation
  doesn't keep.
- **6. Inline intent off Apple is `LampInlineIntent`**, under Foundation's
  names and raw values, which the Mac's tests hold to Apple's. LampCore's
  POSIX spellings are in `LampPOSIX`. Off Apple a volume's capacity for
  important use is not asked. Linux's Foundation finds texts unequal
  whose every run has the same code points and attributes, so the
  grapheme tests compare what is drawn.
- **7. Picture size and MIME type off Apple** come from `LampPictureHeader`
  and `LampMediaMIMEType`, which the Mac's tests hold to ImageIO and
  `UTType` for a fixture of every picture format and every media
  extension. ImageIO reports a picture's stored size: a HEIF's after its
  clean-aperture crop, never turned, and a GIF's canvas. For a file
  ImageIO reads, the header gives ImageIO's size or none. A HEIF gets one
  only when it shows one picture and nothing else but metadata and a gain
  map, has no essential property the reader doesn't know, and isn't turned
  before its crop. A GIF gets one only when its first frame is its canvas.
  The header's doc lists what else gives none.
- **8. Every test file builds and runs on Linux**, and passes there since
  item 10. `check.sh` keeps a ratchet (see Linux as a
  standing check). What Linux does differently is stated in the test that
  meets it, or guarded there with why:
  - `XMLParser.parse()` answers true after reporting an error, where
    Apple's answers false, so core asks `parserError` too (`parsedWhole`).
    A malformed OSIS verse had been read as whole.
  - `JSONSerialization` keys a dictionary by `String`, which joins two
    spellings of one key before core sees them, so `LampBookUnread` can't
    name the one dropped.
  - Paths run to 4,096 bytes, not 1,024.
  - FoundationNetworking gives a `URLProtocol` neither an upload's file nor
    a download's, so the WebDAV tests of those run on Apple only.
  - `String(contentsOfFile:)` reads only a `/proc` file's first page.
  - Swift can't see glibc's `mallinfo2` or `pthread_getattr_np`. The
    instruction counts the measurement suites print are Darwin's alone.
  - Tests pack and unpack through `LampZlib`, which on Apple is NSData's
    encoder.
- **9. Published SQLite files say 3054000** (record 0156). This Mac's SQLite
  already writes that, so the stamp is a no-op here. The Linux digest pins
  are its proof at each site.
- **10. Each platform's trust is stated in its tests.** The deck store
  asks the trust as a parameter, which the apps' store takes from
  `LampSyncIdentityTrust`, so the deck cache's tests vouch for their own
  volume and run on Linux, and one test states what each platform trusts
  unvouched. The probe's 1-second time budget wasn't found: no test has
  one now, and each timed test passed on Linux.
- **11. Each app's pass keeps two promises about an editable collection**,
  checked by `LampSyncEditableInstallChecks` against the app's whole pass:
  another device's unchanged copy, in other bytes, is taken without
  sending anything back, and a change made here during the pass, or one
  whose publication is pending, goes up within two passes. Both apps run
  them: the Mac for notes, highlights and writings, the iPhone for notes
  (all three checks) and highlights. The Mac failed the second: it
  recorded its own export after an install whatever happened, so an edit
  made while the pass downloaded was recorded as sent. Its install now
  answers that export only while the collection is as the gather left it,
  told for notes and writings by the library's revision for their kind,
  read around the import in one turn of the library, and for a highlight
  set by everything its module carries.

## Order

S is under about 150 changed lines, M is 150 to 600, and L is more, or
crosses repos. "Linux build" as a test means the northtail build fails
before the change and passes after it.

| # | Item | Size | Test that fails without it | Apple change |
|---|---|---|---|---|
| 12 | When an Android or Windows app is real: GRDB 7 in core and both apps, then a SQLite core builds, linked without forking GRDB if the build setup holds (see SQLite and GRDB), proven on Linux | L | The check passes with the system SQLite removed from the image | the GRDB major version; a dependency URL only if a fork is needed |
| 13 | Windows file layer, then Android specifics | L each | separate plans | none |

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
- Its ratchet fails the check where a test `Scripts/linux/tests.txt`
  names is no longer listed, fewer tests run than its floor (a skip is no
  run, so a crashed binary or a disabled test counts), a test file none
  of whose tests Linux's Debug build compiles is missing from
  `apple-only-test-files.txt`, which says why for each, or anything it
  reads can't be had. The scan evaluates each `#if` for that build, and a
  condition it can't answer (`compiler(...)`, a module or flag it
  doesn't know) fails the check by name rather than being guessed. `--record` rewrites `tests.txt` from a run the
  ratchet held for, so the floor only rises; `--reset` from any run, for
  a test removed on purpose.
- northtail checks each new core `main` by itself: `watch.sh`, from a
  systemd user timer every 15 minutes, runs `check.sh --host local` on
  clones fetched from GitHub. On the Mac, `watch-notify.sh`, from a launchd
  agent, posts a notification for each failed check and for the commit that
  fixes it, including those that ran while the Mac was off. Not a gate for
  Apple commits; gate only changes to `Package.swift` or the seam files
  until a non-Apple client ships.
- northtail can't check Windows, which needs a Windows runner.

### Workspace sync off Apple

Workspace sync came into core with extraction item 7's last step. Its tests showed two gaps
off Apple. Their tests are guarded to Apple, each with its reason, until the gaps close:

- **Joining-scalar names.** A source path that starts with a joining scalar doesn't keep its
  exact spelling through gather, merge and workspace import.
- **Save and deletion ordering.** A context file's save and the import's deletion check
  don't interleave as they do on Apple, so the save that should survive doesn't.

No client syncs a workspace off Apple yet.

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

Under record 0153's bar, one more, a paragraph, numbered from origin as it
lands:

- **Off Apple, core links a SQLite it builds, under GRDB 7, forking GRDB only
  if the build setup proves fragile** (item 12).

## When the plan closes

This plan is the only place that states the porting rule (the `#if` chooses
the caller, and the Mac's tests hold the portable body to Apple's) and lists
what core does differently off Apple. Before the plan is deleted, write both
where they'll outlast it. Use a decision record if they meet record 0153's
bar, and otherwise a core doc (owner, 2026-12-09).

## Not verified

- GRDB 6.29.3 on Android or Windows (read, not built).
- Windows `stat` details, given from memory.

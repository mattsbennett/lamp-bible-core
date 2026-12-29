# Plan: a `.lamp` that carries its own pictures and recordings, with streamed expansion

## Status (2026-12-03)

Planned by Fable on 2026-12-02; the owner's decisions are at the end. Core's
part is done: C1 and C2 (record 0148), C3, C4a and C4b (0149). The phone's
P1 is 0143 and its P2 (placement and stripped publishing, through core's
`LampModuleMedia.prepare` and `place`) is 0147; the Mac's M1 (import
summary and pass tests) is 0146, and its M2 (the export's "Include media
files", on `mediaToCarry` and `exportModuleCarryingMedia`) is 0151. Every
item is done, and so is the follow-up, the library placing by `prepare` and
`place` (0152).

What landed differs from the plan below in these, each found by review or a
test:

- A table on a kind other than a book, commentary or dictionary (added
  2026-12-22) is dropped and its files counted, not refused (the owner's
  amendment at the end).
- A book whose ID is an installed book's in another case takes no pictures,
  stricter than sync, which shares the folder (0149).
- An install that fails after its database went in keeps the pictures it
  placed; before that, it removes only those still its own (0149).
- The table is stripped with foreign keys off, so a cascade cannot take
  other rows; a path's and digest's lengths are asked of SQLite before
  either is read; a book's web address is never carried.
- The phone installs a picked module in core's library, with the pictures
  placed first, and its next sync pass gathers both. The row copy, combined
  database and publishing step the plan describes on the phone are gone
  (0147).
- The free-space check counts the media once and the rest of the module
  twice, and reads the larger of the volume's two capacities.
- Section 3.3's step 4 ("apply the import's own limits") was not enough:
  three review rounds each found another file the exporter wrote and the
  installer refused. Revised by Fable on 2026-12-03, the import's checks
  have one home (`LampLibrary.importable`), which the export asks of its
  source, of the module it fills, and of that module stripped (0149).

Follow-ups:

- Move the install's heavy work off the library's actor (risk 11); the
  export's already is.
- The Mac's pass adopting `LampExclusivePlacement`.
- Untested, needing a second volume or a full disk: `Modules`, `Databases`
  or a media folder on another volume than the library's root, the 6 GiB
  cap on a real module, and the free-space refusal.
- An export's read of a file by a path whose parent could be swapped for a
  link meanwhile (0149). The window between a picture's placement and the
  record of its identity is closed (0152).

---

Read at `origin/main` after a `git fetch origin` in each repo (remote-tracking refs only; no checkout touched): core `db776070`, Mac `97038e58`, iOS `71adfd4`. The shared checkouts are 40, 174 and 50 commits behind. Nothing was built or run; every "expected" number below is to be measured, not taken from me.

Coordinator's update applied: shipped-phone compatibility is not a constraint. One recorded edge only (section 4).

---

## 1. Facts you have wrong, or that change the sketch

1. **Core already has a streamed unpacker.** `Sources/LampModuleKit/LampZlib.swift` (core 4bbe2634, 2026-10-17) uses `compression_stream` with `COMPRESSION_ZLIB`, 1 MiB chunks, straight to a file. The phone already uses it for every module import and for its bundled database (`BundledModuleDatabase.swift:124`, mapped input). `LampPortableModuleInspector.inspect(compressedData:)` uses it too. What it lacks:
   - it takes a `Data`, so the caller must map or load the compressed file;
   - it has no output cap.
2. **The in-memory sites are the Mac's path, not "every `.lamp`".** `LampLibrary.swift` lines 272, 2469, 4700, 5468 and 6965–6966 are as you list. There are more in LampModuleKit:
   - `LampModuleCompiler.swift:279–280` (`compressAndVerify`, which is `lamp-module build`);
   - `LampPortableModuleInspector.swift:120` (legacy fallback);
   - `LampWebDAVCompatibility.swift:30, 70, 122`;
   - `LampSyncFormatFourMove.swift:319, 352`;
   - `LampCore/LampPersonalFile.swift:89–90`.
3. **The phone has its own in-memory expansion, in the app.** `Lamp Bible/View/ContentView.swift:200` reads the whole file (`Data(contentsOf:)`, unmapped) and runs `NSData.decompressed(using: .zlib)` only to detect the format, then discards the result. A hand import then reads the file twice more unmapped (`ModuleSyncManager.swift:103` and `:1726`) and unpacks it twice more to disk. This is the path a shared file takes on a phone.
4. **`Modules/<sha>.lamp` is named by SHA-256 of the module ID, not of the content.** `LampLibrary.storageKey(for:)` is at `LampLibrary.swift:7155`. Stripping the table changes the file's bytes and its sync digest only. The module's ID, kind, storage key and server path (`<Kind>/<id>.lamp`) stay the same.
5. **"Never-replace installs" exist only for commentary pictures on the Mac.** `LampSyncMacPassLibrary.placeIfAbsent` is private to the Mac. Book pictures are replaced on install: the Mac's `place` (`LampSyncMacPassLibrary.swift:383`) and the phone's `importMediaFromBundle` both remove then copy. Core has no exclusive-move code at all.
6. **The phone takes a hand-imported module's ID from the file name.** `importModuleFromFile` (`ModuleSyncManager.swift:1728`) strips `.lamp` from the name, and `validateOwnership(expectedID:)` then refuses a file whose payload names another ID. A shared file renamed by AirDrop or Files ("ESVSB 2.lamp") fails on the phone today.
7. **The phone publishes a hand-imported module's bytes as received.** `publishImportedFile` (`LibrarySyncPass.swift:1894`) writes them over the server's copy, because an installed module keeps no file there. Unless the phone strips first, a media-carrying file goes to the NAS whole.
8. **`.lamp` is already three shapes on the phone.** `DevotionalSharingManager` writes a single shared writing as plain JSON, or as a ZIP (PK header) with a `media/` folder, both named `.lamp`. From reading `personalDevotionalCandidates`, the Mac would fail both with `decompressionFailed`; I did not run it.
9. **`RichModulesPlan.md` says "files never inside the `.lamp`", and 0095 says "One writer".** The new record must amend both in words.
10. **The bundled archive is 130,421,507 bytes** (`lamp-bible-modules/modules_db/bundled_modules.db.zlib`, 2026-12-01). The 708 MB expanded figure in memory was measured on the 111 MB build, so today's is larger.

---

## 2. Verified facts

**Core**
- `LampLibrary` is an `actor`. `install(from:)` (`:256`):
  1. maps the source (`.mappedIfSafe`) and expands it in memory;
  2. writes a temp SQLite in the system temp folder;
  3. runs `inspectDatabase` (with `quick_check`), `validateIdentifier` and `LampPortableModuleInspector.validateOwnership`;
  4. writes `Databases/<key>.sqlite`, then `Modules/<key>.lamp`, each with `.atomic`.
- Identity comes from the payload: `module_format(module_id, module_type)`, else per-kind tables (`inspectDatabase` `:6319`; `LampPortableModuleInspector.inspect`). Ownership is checked over a fixed table list, so an unknown table is ignored by every inspector.
- The content digest is `LampSyncContentRevision.digest(forFileAt:)` over the `.lamp` bytes. `installedModuleFiles()` hands those files to sync.
- `exportModule(moduleID:format:to:)` (`:345`) copies `Modules/<key>.lamp` verbatim. `LampModuleExportFormat` is `CaseIterable` and feeds the Mac's format picker.
- Sync plan (`LampSyncFilePlan.change`): media is `.download` when absent here, `.upload(.ifAbsent)` when never sent, and otherwise nothing. A path's bytes never change. A read-only module both sides changed is "replaced wholesale" by the server's copy (`LampSyncMacPassLibrary.reconcile`, default case).
- `LampSyncPassLibrary.install` returns nil when "a read-only module is stored as it arrived", so the downloaded digest is recorded.
- Folder rules, in `LampBookMediaFiles`:
  - `libraryFolders` gives `Media/Books/<id>` (plus three older read layouts) and `Media/Commentaries/<id>`;
  - `cacheFolders` gives `ModuleMediaCache/<id>` and `CommentaryMediaCache/<id>`;
  - `relativePath(forFilename:kind:)`, `installURL(forRemotePath:folders:otherModules:)`, `installURL(forCommentaryRemotePath:ids:folders:)`, `url(for:in:)`, `isNamedAsItself` and `isReachedWithoutLinks` cover names, placement and lookup.
- Media entries are `book_modules.media_json` for a book and each volume's `media_json` for a commentary (`LampCommentaryReader.media(in:module:bookNumber:)`, in LampCore). Both decode as `LampBookMedia`.
- `LampSyncLocalWork` (Mac) marks `Modules` and `Databases` by directory date, and `Media/Commentaries` plus each folder in it. `Media/Books` is not marked: a book's pictures are assumed to arrive with the book.
- Core already calls the SQLite C API directly (`LampSyncFormatFourMove.swift` imports `SQLite3`), and GRDB re-exports it. Incremental blob I/O needs no new dependency.
- `lamp-module verify <module.lamp>` installs into a temporary `LampLibrary`, which makes it a ready install harness.
- Next free record number at `db776070` is 0137. 0088 and 0089 are gaps; don't reuse them.
- Real sizes:
  - ESVSB is 314 pictures, 57 MB, largest 769 KB (263 jpg, 51 png); `ESVSB.lamp` is 10.9 MB.
  - `NIC.lamp` is 88.7 MB for a 375 MB database.
  - `RichModulesPlan.md` already records a 1 GB peak producing NIC's `.lamp` ("compressed and verified").

**Mac**
- Hand import: `AddToLibraryView.fileImporter` → `LibraryModel.install(_:)` (`LibraryModel.swift:643`) → `library.install(from:)` → `LampLibraryAddition.installSummary`.
- `LibraryModel.openDataFile` → `importPersonalDevotional(from:)` expands any `.lamp` in memory (site 2469) before deciding it is not a writing.
- Sync install: `LampSyncMacPassLibrary.install` `.module` case (`:235`) → `library.install(from:)`, then `commentaryMediaPlacement.add(commentary:)`. Bodies are on disk already.
- Export: `ModuleExportWizard` → `library.exportModule`.

**Phone**
- Hand import: `ContentView.handleLampFileImport` and `ModuleManagerView.handleLampImport` → `ModuleSyncManager.importModuleDocumentFromFile` → `importModuleFromFile` → `importModuleFromSQLite`. That unpacks to disk, ATTACHes, and copies named rows into one combined database. Then `publishImportedFile`.
- Sync import: `importRemoteModuleSnapshot(snapshot.data)` holds the compressed body in memory.
- Read-only modules are `heldWithoutAFile`. The phone has no per-module file or database, and no exporter for a book or commentary.

---

## 3. The design

### 3.1 The table (owner decision kept: one row per file)

```sql
CREATE TABLE module_media (
    path   TEXT    NOT NULL PRIMARY KEY,  -- the file's path inside the module's media folder
    size   INTEGER NOT NULL,              -- bytes
    sha256 TEXT    NOT NULL,              -- lowercase hex of the bytes
    bytes  BLOB    NOT NULL
);
```

- **`path` is what sync already calls the file.** It is the tail of `BookMedia/<id>/<path>` or `CommentaryMedia/<id>/<file>`, which is `LampBookMediaFiles.relativePath(forFilename: entry.filename, kind:)` for an entry in the module's own media list. The exporter writes that; the importer recomputes the allowed set from the same database and compares bytes.
- **Bytes are read and written through `sqlite3_blob_open/read/write`** in 1 MiB chunks, with `zeroblob(size)` on insert, so no file is ever a `Data`. This keeps "one row per file" and bounds memory.
- **Per-file cap** must sit under SQLite's blob limit (1,000,000,000 by default; read the real one with `sqlite3_limit`).
- **Compilers never write the table.** It needs no entry in `LampModuleCompiledSchema`; say so there, as for `module_format`.
- **Books and commentaries only.** The table on any other kind is refused.

### 3.2 Import

One core function prepares a file off the library actor. `LampLibrary` then does only the renames.

1. **Stream** the source file to a staging file: `FileHandle` in, chunks out, capped.
2. **Inspect** identity and ownership as today.
3. **If there is a table:** validate it (section 6), then stream each blob to staging, checking size and SHA-256.
4. **Strip:** on the scratch copy set `journal_mode=OFF` and `secure_delete=OFF`, `DROP TABLE module_media`, `VACUUM INTO` a new file, `quick_check` it, and compress it with `LampZlib.compress(fileAt:to:)`.
5. **Place the pictures** where sync would place the same file, moved in exclusively and never over anything.
6. **Then** rename the database, then the `.lamp`, into place.
7. **Report** per file: placed, already here, or left alone with the reason.

With no table, the stored `.lamp` is the source file byte for byte (a file copy, not a recompress), exactly as today.

**Changes to your sketch, each argued:**

- **Staging is a hidden folder at the library root, never inside `Databases/` or `Modules/`.** `LampSyncLocalWork` reads those two folders' dates. A module on the server that fails to install would otherwise create and remove a partial there on every pass and start the next pass for ever. That is the loop 0095 records for pictures. Same volume, so the final step is `rename(2)`.
- **Pictures go in before the module.** `Media/Books` has no mark of its own. If the module landed first, a pass could start, gather half the pictures, and leave the rest until something else starts a pass. If placement fails on I/O, the import removes only the files it placed itself and fails whole.
- **Placement is "where sync would put it", not a second set of rules.** Build the remote path and ask the functions the passes ask:
  - `installURL(forRemotePath:folders:otherModules:)` for a book;
  - `installURL(forCommentaryRemotePath:ids:folders:)` for a commentary.

  Everything an import places is then something sync can carry. A commentary whose ID is not a plain name gets its text and core's existing reason (`unsynced(commentaryID:)`) for its pictures.
- **Never-replace for books too**, stricter than the book pass. Sync never updates a media path, so a replaced local picture would differ from the server and every other device with no way to converge.
- **The never-replace primitive moves into core.** It is a port of the Mac's `placeIfAbsent` with its `ExclusiveMoves` seam and tests. Per the standing rule, how a book's pictures are installed is core's. The Mac's pass can adopt it later; that is not on the critical path.
- **A media-carrying module arriving by sync is handled the same way.** You drop files on the NAS by hand. The Mac's `install` returns nil, so the recorded digest is the downloaded one, and the next pass uploads the stripped file `.ifRevision` and the pictures `.ifAbsent`. Two passes converge, and no device downloads the heavy copy again.
- **The phone strips before `publishImportedFile`.** Otherwise the NAS holds each picture twice and every phone downloads the heavy file into memory.
- **The phone reads identity from the payload**, or a renamed shared file fails.
- **The invariant to write in the record:** a `.lamp` in a library or on the server never holds `module_media`; a `.lamp` being shared may.

### 3.3 Export (Mac)

A new `LampLibrary` method, not a new `LampModuleExportFormat` case (the enum is `CaseIterable` and would appear for every kind).

1. Stream `Modules/<key>.lamp` to a scratch database.
2. For each media entry, find the file with `LampBookMediaFiles.url(for:in:)`. Skip web addresses and files not here.
3. Insert each by incremental blob write, with SHA-256 taken in the same pass. Re-stat the file before and after: the book pass copies in place, so a picture being replaced could otherwise be embedded short.
4. Apply the import's own limits, so Lamp never writes what it would refuse.
5. Compress to a partial, verify by streamed digest, and rename.

It returns counts: files, bytes, named-but-missing, and web addresses skipped. A second method gives the same counts without writing, for the wizard's toggle ("314 pictures, 57 MB").

Also add `lamp-module embed-media <module.lamp> <folder> <output.lamp>`. It builds ESVSB-with-pictures from `lamp-bible-modules` without the app, and it builds the test and measurement fixtures.

---

## 4. An older phone (recorded edge, not a constraint)

From the code at iOS `71adfd4`:
- it installs the text and ignores the table, because its importers copy named tables;
- it places no pictures;
- it publishes the whole file to the server;
- its format probe expands the file in memory, so a large one may be killed.

A new Mac that meets that server copy strips and republishes it.

---

## 5. Is the stored module deterministic, and does it matter?

- **Same device, same OS: expected yes.** `VACUUM INTO` and Apple's encoder have no clock or randomness. Pin it with a test (install twice, same digest); I have not run it.
- **Across devices or OS updates: no.** A `.lamp`'s bytes carry the writing SQLite's version (header offset 96, per the Linux probe), and `VACUUM` moves the change counter and schema cookie. The stripped file is also not byte-equal to the sender's own module.
- **It matters little.**
  - Identity is the ID.
  - A differing digest is "the file changed" and costs one transfer of the text.
  - If two devices import the same file at once, the plan sees both changed and takes the server's copy wholesale; the content is the same.
  - No loop, provided an install with no table stores the file untouched. That is the test that must exist.
- **Rejected:** carrying the sender's stripped `.lamp` verbatim inside the shared file for byte-exact identity. That is two copies of the text in one file, and they can disagree.

---

## 6. Validation, all before anything is written

Structural failures refuse the whole file and leave the library untouched.

| Check | Rule |
|---|---|
| Stream | Output cap and free-space check; truncated input throws. |
| Database | `quick_check`, identity, `validateIdentifier`, `validateOwnership`, as today. |
| Table shape | A table (not a view), with rowid, exactly the four columns. |
| Kind | Book or commentary; else refuse. |
| Column types | `typeof` is text / integer / text / blob. The blob is never loaded; `length(bytes)` and `typeof` are answered from the record header (confirm with the footprint test). Core's open follow-up notes that a GRDB `String` read of a BLOB stops the app, so read through `typeof` guards. |
| Names | Valid UTF-8 and no NUL. The built remote path passes `LampSyncFolderLayout.kind(of:)` as the right media kind, which is the reviewed rule for hidden parts, `..`, backslashes, plain names and 255 bytes. |
| Belongs to the module | `path` is in the set the module's own media entries give, compared as bytes. |
| Collisions | No two rows share a `fileSystemKey`; none is a folder another row lies in. |
| Sizes | `length(bytes) == size`, `size ≥ 1`, per-file, total and count limits. |
| Kinds | The entry's `type` is `image` or `audio`. No decoding of the bytes (decision D8). |
| Bytes | While staging: count equals `size` and SHA-256 equals the row's. |

At placement, per file and never refusing the module:
- the same bytes already there count as done;
- other bytes, or anything but a file, are left alone and reported;
- a folder reached through a link, or not this module's (`isNamedAsItself`, no folder for the ID), places nothing and says why.

---

## 7. Streaming

**API: keep `compression_stream` with `COMPRESSION_ZLIB`, inside `LampZlib`, on both platforms.**
- It is the codec that writes the files (raw DEFLATE, level 5), it is already tested, and both apps share the one file.
- `InputFilter`/`OutputFilter` are wrappers over the same stream that allocate a `Data` per chunk.
- zlib with `inflateInit2(-15)` would decode identically and is what a Linux port needs, but the encoder must not change: module digests are pinned and a byte change republishes everything. Keep it one file to swap.

**What core adds**
- `LampZlib.decompress(fileAt:to:maximumBytes:)`, reading through `FileHandle`. `.mappedIfSafe` falls back to a full read on volumes it does not trust, and a picked file may be on the NAS or iCloud.
- A streamed verify: digest of the expanded stream against the source file.
- A pin that `compress(fileAt:to:)` writes `NSData.compressed(using: .zlib)`'s bytes. It keeps its mapped input and chunked output.
- A pin on what the old path did with trailing bytes after the stream's end, kept as is.

**Where it replaces the in-memory paths**

| Site | Change |
|---|---|
| `LampLibrary:272` install | Streamed to staging; renames, not `.atomic` writes. |
| `:5468` bundled archive | Streamed to the existing `.bundled_modules-<uuid>.sqlite`, under the existing lock; an uncompressed archive is copied, not loaded. The largest win. |
| `:2469` writing candidates | Streamed. |
| `:4700` study archive | Takes a URL, streamed. |
| `LampModuleCompiler:279` | `compress(fileAt:)` plus streamed verify (the NIC 1 GB peak). |
| `LampPortableModuleInspector:120` | `LampZlib.decompress`. |
| Phone `ContentView:200`, `ModuleSyncManager:103, 1726` | One streamed unpack per import, shared by detection, validation and the row copy. |
| Left as they are | `:6965`, `LampPersonalFile:89`, `LampWebDAVCompatibility`, `LampSyncFormatFourMove`. These are the reader's own notes, writings and highlights behind `Data`-in/`Data`-out APIs, never media. One follow-up. |
| Left as it is | The phone's sync download (`LampSyncRemoteFile.data`). Bounded by text size once nothing on the server carries media. Follow-up. |

**How to measure**
- **Release**, one fresh process per case, five runs, medians of peak memory footprint, wall time and instructions retired.
- Install cases: `/usr/bin/time -l .build/release/lamp-module verify <file>`.
- Bundle and compile cases: a gated suite in the shape of `LampReviewMeasurementTests` (`LAMP_STREAM=1`, one test per process, `ri_lifetime_max_phys_footprint`), with a scratch library root.
- Inputs:
  1. the real bundled archive (130 MB);
  2. `NIC.lamp` install and NIC `build-series`;
  3. a synthetic media-heavy module: a small book plus about 400 MiB of seeded incompressible bytes in a table, usable before and after;
  4. the real ESVSB with its 314 pictures, kept out of the repos.
- **Before** at core `db776070`, **after** at each landing; numbers go in the record.
- In the normal Debug suite, a bound that bites: unpack 64 MiB of incompressible data with footprint sampled at each chunk write, and assert growth under 16 MiB. Confirm by mutation that a `Data(contentsOf:)` version fails it.
- Phone: the same bound in a simulator unit test, and on your device the minimum of `os_proc_available_memory()` logged across an import of case 3.

---

## 8. Owner decisions, each with a recommendation

- **D1. Table shape.** One row per file with incremental blob I/O, as you decided. Chunk rows only if a file over about 1 GB is ever wanted.
- **D2. Kinds.** Books and commentaries only. Notes and writing modules use a different folder family and merge on import; the phone's ZIP share of a single writing already exists and should converge later.
- **D3. Export from the phone.** No. It keeps no module file and would have to rebuild one from its combined database through column lists, where fields are known to be lost.
- **D4. Limits, the same on both apps.** 512 MiB per file, 4 GiB of media, 20,000 files, 6 GiB expanded, plus a free-space check. These are my proposal with no measurement behind them.
- **D5. A table that fails validation.** Refuse the whole file. Nothing Lamp writes fails it.
- **D6. A picture whose bytes differ from one already here.** Left alone and reported; the module installs. A changed picture needs a new file name.
- **D7. A media-carrying module arriving by sync.** Place the pictures, store it stripped, republish it stripped.
- **D8. Checking that bytes really are an image or audio.** No. Sync applies none, and both accounts own the content.
- **D9. An export with pictures missing here.** Export what is here and say how many are not.
- **D10. Phone identity from the payload.** Yes; needed for renamed files.
- **D11. `lamp-module embed-media`.** Yes.
- **D12. Records.** Two: streaming with its measurements, and the media table, amending 0029's media line and 0095's "One writer".

---

## 9. Order

Each item lands green on Debug arm64. Tests use temporary library roots and nil application-support URLs.

**First item — core C1: measure today, then the file-to-file unpack.**
The harness and the "before" numbers land first, then `decompress(fileAt:to:maximumBytes:)`. Tests:
- equality with `NSData.decompressed` over fixtures;
- truncated input throws and leaves no file;
- a cap exceeded throws;
- the footprint bound;
- the compress-bytes pin.

**C2 — core: replace the sites in the table above; staging at the library root.** Tests:
- the stored `.lamp` equals the source bytes;
- the installed database equals the expanded source;
- a failed install moves neither `Modules`' nor `Databases`' date, and leaves the previous module readable;
- the bundle-race tests with real processes still pass;
- compiled fixtures keep their digests.

Then the "after" numbers.

**P1 — phone (needs C1 only).** One streamed unpack per import, identity from the payload, no `NSData.decompressed` on the path. Tests:
- a renamed file imports;
- the footprint bound.

**C3 — core: the never-replace primitive.** The Mac's tests ported:
- same bytes;
- other bytes;
- a folder in the way;
- an arrival mid-install through the seam;
- `EXDEV`;
- no exclusive rename;
- nothing ever removed.

**C4a — core: read, validate, stage, strip, install with a report.** Tests:
- a round trip;
- installing twice gives the same bytes;
- every table's rows equal the original's;
- the hostile matrix from section 6, each case leaving the library root unchanged;
- never-replace;
- a linked folder;
- a plain module installing exactly as before;
- the footprint bound with a 64 MiB blob.

**C4b — core: embed, export, CLI, record, `Schemas/README.md`, the `RichModulesPlan.md` line.** Tests:
- export then import into a second library reproduces every byte;
- the exporter never writes what the importer refuses.

**M1 — Mac (after C4a).** Import summary, plus fake-server pass tests:
- a hand import publishes the module and its pictures;
- a server module carrying the table ends stripped, with its pictures as members.

**M2 — Mac (after C4b).** The export wizard's toggle.

**P2 — phone (after C4a).** Place on hand and sync import; publish stripped bytes.

---

## 10. Who owns what

- **Core (another session; lamp-bible-core-56 coordinates):**
  - `LampZlib` and every site in core;
  - staging and the placement primitive;
  - the table's format, validation, staging, strip and embed;
  - `LampLibrary`'s install and export API;
  - the CLI, the records, the schema README and the measurement harness.

  **Core builds C1 first; P1 and C2 need nothing else.**
- **Mac:** import summary, export toggle, pass tests, and a check that `LampSyncLocalWork` ignores the staging folder.
- **Phone:** its import path onto core's unpack, placement with its `cacheFolders`, stripped publishing.
- **Modules repo:** nothing required.

---

## 11. Risks

- **The actor.** `LampLibrary` is one; a long install on it stalls every read. The heavy work must be `nonisolated`.
- **Encoder bytes.** If streaming changes what the compiler writes, digests move and everything republishes. The pin guards it.
- **Disk.** An import needs about three times the file's size for a moment (source, expanded database, staged pictures). Check before starting; clear stale staging on the next import.
- **`quick_check`** reads the whole expanded file; time grows with media size.
- **A pass running during an import** sees each picture whole but may gather only some; the rest go in the next pass.
- **Import placements skip two checks only the Mac's gather makes** (IDs the manifest names, and its walk from `Media` down). The gather still refuses to publish from a folder two IDs share, so the worst case is pictures shown here and reported as not sent.
- **Unverified by me:** `VACUUM INTO` determinism, the `length()` header read, Apple's blob limit, and the Mac's behaviour on the phone's ZIP `.lamp`.

## 12. Left out

- Notes and writing modules.
- Phone export.
- The personal archives' in-memory compress.
- The phone's in-memory sync download.
- Updating a changed picture.
- Removing a module's media folder with it.
- A retry for a failed picture.
- The Mac pass adopting core's primitive.
- The bundle marker being only a size.
- Licensing, signing and encryption.

### Critical Files for Implementation
- /Users/matthewbennett/Documents/Personal Repos/lamp-bible-core/Sources/LampModuleKit/LampZlib.swift
- /Users/matthewbennett/Documents/Personal Repos/lamp-bible-core/Sources/LampCore/LampLibrary.swift
- /Users/matthewbennett/Documents/Personal Repos/lamp-bible-core/Sources/LampModuleKit/LampBookMediaFiles.swift
- /Users/matthewbennett/Documents/Personal Repos/lamp-bible-macos/Sources/LampBibleMacSupport/LampSyncMacPassLibrary.swift
- /Users/matthewbennett/Documents/Personal Repos/lamp-bible-ios/Lamp Bible/Data/ModuleSyncManager.swift

## Owner decisions (2026-12-02)
- D2: books and commentaries only.
- D3: phone imports only; export from the Mac.
- D6: a picture whose bytes differ from one already here is kept as it is and reported; the module installs.
- Old iPhone versions are not a constraint (owner: "don't need to worry about old iphone versions").
- Started: owner said "go" on 2026-12-03 (it was "not yet" on 2026-12-02); handed to lamp-bible-core-55 for core's part. The other decisions (D1, D4, D5, D7–D12) are the plan's recommendations, unconfirmed.
- Amends section 6's "Kind" row and D2 (owner, 2026-12-02): a `module_media` table on a kind this version doesn't place media for (notes, writings, any other) is **ignored, not refused**. The module's text imports as usual, the table is dropped from the stored module like any other, and the import reports that its pictures were skipped because this version doesn't place them yet. Why: once there are more users, not everyone updates; when notes and writings later gain media, an app from before that must still import the text instead of refusing the file. Structural checks still refuse a malformed file for every kind (a corrupt database, a table of the wrong shape); only "a kind we don't place media for" becomes skip-and-report. Test that bites: a notes module carrying the table installs its text, stores no table, places nothing, and reports the skip.

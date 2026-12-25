# Architecture and extraction plan

## Dependency direction

```text
         lamp-bible-core  ◀──  lamp-bible-modules
          ├─ Schemas           (sources, fixtures and the bundle,
          ├─ LampModuleKit      built with lamp-module)
          └─ LampCore
             ▲       ▲
             │       │
 lamp-bible-ios   lamp-bible-macos
```

Neither application repository may define a second `.lamp` schema or compiler. Platform UI calls into `LampModuleKit`; module compatibility tests are shared at the package boundary.

## Extraction order

1. Module format contracts, validation, compilation, and import inspection.
2. Module-native installation and translation reading services.
3. Foundation-only reference and text models.
4. GRDB module records and database migrations.
5. Search and richer reader data services.
6. Notes, highlights, devotionals, plans, and quizzes. Personal notes, highlight spans, and plan progress now share the user-data store; notes and highlights also have canonical JSON round-tripping, deterministic editable-data merging, and iOS-compatible portable compilers, while the remaining formats continue incrementally.
7. Semantic presentation decks, including versioned JSON validation, shared document storage, QR/manual pairing, fresh connection challenges, and a tested authenticated-encryption and TCP-framing contract; rendering and Network.framework transport lifecycles remain platform concerns.
8. Storage and sync protocols, followed by platform-specific provider adapters.

UIKit, AppKit, WidgetKit, application lifecycle, camera/photo pickers, share sheets, and platform background execution remain in their app repositories.

## Module format compatibility

The current installable `.lamp` format is raw-DEFLATE-compressed SQLite. Version 1 output must remain readable by the shipping iOS importer. New metadata columns must be additive, and legacy files without them must remain supported.

`LampModuleBundle` stores whole `.lamp` files in share order in a `.lampbundle`
zip without further compression. Opening reads the end record and central
directory, lists the modules and counts safe names it doesn't recognise.
Unpacking checks the local headers and streams each module into its own
numbered folder. A CRC-32 mismatch or any other failure rolls back the unpack.

Before a compiler is considered complete, fixture tests must perform this round trip:

```text
JSON → validate → temporary SQLite → integrity checks → .lamp → production importer → record assertions
```

The JSON Schemas under `Schemas/` are canonical. `SchemaFilesTests` checks that every module kind has one, that the examples beside them compile, and that the inspector requires what the commentary schema does. The inspector holds a 2.3 commentary to that schema itself, through `DraftSevenEvaluator` (a strict draft-07 evaluator of the keywords Lamp's schemas use, which compiles the schema once and refuses a keyword it does not read) over the copy embedded in `CommentarySchemaText.swift`, generated from the file and held byte-equal to it; only a volume the schema admits is built. `CommentarySchemaTests` reads the schema whole and holds its block definitions to the book's, `CommentarySchemaDifferentialTests` holds that what it admits the builder accepts and what it refuses the inspector refuses, and `LinkTargetSchemaTests` holds each schema's link target to `LampLinkTarget.destination(in:)`.

## Sync

A library syncs file by file. Each module, collection, picture, deck,
review record and workspace file is its own file on the server, at the path
`LampSyncFolderLayout` gives its kind. One small object beside them, the
settings bundle (`LampSyncSettingsBundle`), carries the library manifest
(`LampSyncLibraryManifest`: each member's revision and each tombstone), the
shared preferences and the ledgers. Every device read-merge-writes the
bundle through `LampSyncSettingsStore` under a strong revision; each other
file has a conditional write of its own (`LampSyncConditionalWrite`). Each
device keeps `LampSyncFileRecords`, what it last agreed with the server at
each path.

A conflict list reads the previews and both copies together. A choice or
dismissal checks those copies again in the write that clears the pair. A
writing kept alongside the local one gets its own ID and pictures in the
same collection. If a picture is unavailable, both copies stay pending.

A writing import can compare across My Writing and editable writing modules.
New entries go to the selected collection. Updates and undo follow each
writing’s current owner and require the copy the importer read.

The workspace layouts, providers and backup use `LampPath` in LampModuleKit.
It splits paths at each slash scalar and checks directory prefixes by the
UTF-8 bytes of standardized paths. Workspace keys retain Swift string equality.
The layouts decide which names travel and where to use NFC.

What becomes of each path is `LampSyncFilePlan`'s decision, from the
device's file, its record and the manifest. The rules are modelled in
`Verification/SyncMerge.lean`, and `Verification/coverage.json` names the
boundary each sync source keeps to the model.

`LampSyncBundlePass` orders a pass: it reads or claims the bundle, takes in
what moved before it sends anything, writes every file, tombstone and
adoption in one bundle update, and reaps only after that update. It talks to
a `LampSyncRemoteStore` (WebDAV or a folder) and a `LampSyncPassLibrary`.

`LampSyncLibraryPass` is that pass over a `LampLibrary`:

- It gathers what the library holds (`LampSyncLocalFiles`, with
  `LampPlainMediaPlacement` for commentary and lexicon pictures) and what it
  has deleted (the personal ledger, `LampPresentationDeckSync`,
  `LampSyncRemovedModules`).
- It runs the engine with `LampSyncLibrarySide` as its library.
- It applies and contributes the bundle's settings (`LampSyncBundleSettings`)
  and ledgers (`LampSyncBundleLedgers`), and saves the records.
- Every pass gathers and plans writing documents. The client's workspace
  setting controls the other files. `LampWorkspaceSync` exports their
  published paths and imports staged trees on `LampWritingWorkspaceFiles`.
- `LampLibrary.personalChangeStamp()` changes with every change to personal
  content on this device. A client compares it with the one read before its
  last good pass. What a pass takes in changes it too, so one quiet pass
  follows an arrival. A pass that finds nothing new leaves it alone.
- `LampSyncLocalWork` gives the marks a client compares to start a pass when
  something no ledger records has changed.
- `LampSyncEditableInstallChecks` hold what a pass promises about an
  editable collection. Core runs them over `LampSyncLibraryPass` on a real
  library, on Linux too, and the Mac over its own whole pass.

The Mac runs `LampSyncLibraryPass` from `LibrarySyncController`, passing
its device name and workspace setting. The controller keeps
scheduling, credentials, status, offloads and the move from the older
layout. The phone runs `LampSyncLibraryPass` from `LibrarySyncPass`, after
its older store has moved into the library. It supplies its own settings
part, mirrors decks separately and leaves workspace files other than
writing documents out. Its settings database and provider switch use
`LampSyncSettingsPlanner` and `LampSyncBackendTransition`.

A library still in the older layout, one archive of the whole library
(`LampSyncArchive`, read through `LampSyncArchiveRemote`), is moved to this
one by `LampSyncLibraryMigration`; the archive types remain for that move.

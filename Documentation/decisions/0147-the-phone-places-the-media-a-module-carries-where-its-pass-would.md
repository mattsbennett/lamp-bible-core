# 0147. The phone places the media a module carries where its pass would, and publishes it without

Status: Accepted (iOS, P2 of the media-carrying lamp plan; core's half held
by `LampModuleMediaPreparationTests`, the phone's by
`CompiledModuleLandingTests`: `testABookCarryingItsPicturesPlacesThemWhereTheReaderAndThePassLook`,
`testAPictureAlreadyHereIsKeptAndTheBookStillGoesIn`,
`testABookThatFailsToGoInTakesItsPicturesWithIt`,
`testACommentaryCarryingItsMediaPlacesItInItsOwnFolder`,
`testACommentaryPictureNamedInAnotherCaseHereIsNotAdded` and
`testTheLibraryTakesAModuleWithoutTheMediaItCarried`).

## Context

C4a taught `LampLibrary.installReporting(from:)` to take in a `.lamp` that
carries its pictures and recordings in a `module_media` table: checked,
staged, placed where sync would put them and never over anything, and the
module stored without the table. The phone installs a picked module
in the same library, but reads its pictures through `ModuleMediaStorage`:
from its cache folders until sync claims the library, and from the library's
own folders after. An install that left the pictures to the library could
put them where the phone's reader and its pass don't look.

The plan's P2: place the pictures where the phone looks, and store and
publish the module without them. The owner's decisions stand: a table on a kind
that places none is dropped and reported, never refused; a picture of that
name already here is kept and reported; a malformed table refuses the file.

## Decision

**Core gives a caller with its own library the library's steps**, in
`LampModuleMediaPreparation.swift`, so both apps refuse and accept the same
tables and report each file the same way:

- `LampModuleMedia.prepare(databaseAt:moduleID:kind:stagingFolder:beforeStaging:)`
  checks the table (`inspect`), stages each file in a folder of the call's
  own, checking its size and sha256, and strips the module (`strip`),
  whenever a table is present, skipped kinds included. It then requires the
  stripped module to read as the module the caller named, by sync's rule
  for a listed ID (`matchesContentIdentity`, so the notes collection may
  declare its retired alias), or to name none, as an older highlight export
  does. `beforeStaging` is told the space needed (the files carried, and the
  rest of the module twice), the dropped rows of a skipped kind counted out,
  and each app keeps its own volume policy. A failure removes what the call
  staged.
- `LampModuleMedia.place(_:destination:isNameTaken:placement:placed:)` puts
  each file at the caller's `destination(path)` through
  `LampExclusivePlacement`, and reports it as the library does: placed,
  already here, other bytes, not a file, or no place here (no destination).
  A name the caller's rules say is taken (`isNameTaken`) is left alone as
  other bytes, with nothing written.
- `LampModuleMedia.Placed` knows a placed file by the staged file's identity,
  taken before it moved: a rename or a link keeps it, so a file another
  process puts in its place in the instant after is never taken for it, and
  undoing an import removes a file only while it is still the one placed.

The library moves onto these (core-55), so there is one mapping. Core d46e519f; iOS f74a264.

**The phone's import by hand** (`ModuleSyncManager.importModule(fromDatabaseAt:)`)
runs `prepare` on the unpacked module after its kind, identity and ownership
are checked, then does the following. Highlights carry no pictures and are
merged into the library's by core instead.

1. Places the files where its own sync pass would put the same files
   (core's `LampSyncLibrarySide`), asking the functions the pass
   asks: a book's with `installURL(forRemotePath:folders:otherModules:)` over
   `bookFolders`, `otherModules` being every ID held here as another kind
   (`moduleIDs(otherThan:)`); a commentary's with
   `installURL(forCommentaryRemotePath:ids:folders:)` over its own folders,
   told apart from the other commentaries here, and
   not where its folder holds the name in another case
   (`ModuleSyncManager.otherSpelling`), which could show the wrong picture. A
   dictionary's go by the same rules as a commentary's. What it places is
   then what the pass gathers, and may send, as members.
2. Installs the module in the library (`installReporting`): the stripped
   database packed again, or, for a module that carried no table, the picked
   file byte for byte.
3. If the install fails, removes what it placed (`removeIfStillHere`). Once
   the module is in, the pictures are its own.

The pictures go in before the module, as on the Mac, so a pass starting
meanwhile never finds the module with only some of them.

The next pass weighs the library's file against the server's as it does any
other, and gathers the pictures from where they were placed. The plan's invariant holds on the phone: a `.lamp` in the library
never holds `module_media`.

**The confirmation says what became of the media**
(`LampModuleMediaReport.account`, shown by `LampToast.imported`), in the
Mac's words (0146), a sentence for each outcome that happened: "314 media
files added.", "already here", "kept as they were (a different file with
the same name was already here)", "couldn't be put in place", and "skipped:
this kind of module doesn't carry media files in this version", with "on
this device" where the Mac says "in this library". "Media files", as on the
Mac, not pictures and recordings. When any file was kept out, the
confirmation is marked and stays longer, so it is seen.

**Free space**: the phone refuses an import that would leave it under 64 MiB
free (`requireFreeSpace`), as the library does.

## Left

- **A pass running while an import that then fails.** The pictures go in
  before the module, so a pass gathering in between may send some of them up
  as members, and rolling back the import removes only the files here. The
  server then holds pictures for a module that didn't go in, which the next
  import of it finds already there. The order is the plan's, so a pass never
  finds the module with half its pictures, and the library's own install
  has the same window. Holding passes off during an import would trade a
  rare stray file for a lock between the import and every pass.

## Rejected

- **Copying C4a's checks into the phone.** Two copies of the hostile-table
  rules would drift, and the plan asks both apps to refuse and accept the
  same tables.
- **The phone's own report type, or its own words.** The library's
  (`LampModuleMediaReport`) says the same things, and the Mac's sentences
  are the ones the owner reads there. A first draft counted pictures and
  recordings by the module's declared types; it went for "media files", so
  the two apps say the same.

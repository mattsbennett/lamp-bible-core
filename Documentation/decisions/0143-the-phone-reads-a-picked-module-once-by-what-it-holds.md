# 0143. The phone reads a picked module once, by what it holds

Status: Accepted (iOS, P1 of the media-carrying lamp plan; held by
`CompiledModuleLandingTests`: `testARenamedModuleFileImportsUnderTheIDItHolds`,
`testReadingAModuleFileKeepsItsBytesOutOfMemory`,
`testADocumentKeepsTheFileAsItWasRead`,
`testABookJSONKeepsTheFileAsItWasRead`,
`testAFileDeclaringAKindItDoesntHoldIsRefused`,
`testAnOlderHighlightExportGoesByItsFileName` and
`testAnInstalledPlanIsFoundAsInstalled`).

## Context

A `.lamp` shared to the phone (Files, AirDrop, Open In) went through three
reads. The screen's format probe read the whole file unmapped and expanded
it in memory with `NSData.decompressed(using: .zlib)` only to see that it
was a module, then threw the result away. `moduleType(forDocumentAt:)` read
it again and unpacked it to disk to find the kind. `importModuleFromFile`
read it a third time and unpacked it again to copy the rows. The second and
third unpacks were streamed (`LampZlib.decompress(_:to:)`), but each took the
compressed file whole as a `Data`, and the probe held the expanded database
in memory too. The media-carrying lamp plan's files are larger than any
module so far, so a large one could get the app killed before it was read.

The phone also took the module's ID from the file's name, stripping `.lamp`,
and `validateOwnership(expectedID:)` then refused a file whose rows named
another ID. A shared file renamed on the way ("ESVSB 2.lamp", as AirDrop and
Files name a second copy) could not be imported. The duplicate question
looked up the same name, so it never matched, and it never looked at books,
which are kept in their own table.

## Decision

A picked file is read once into a `ModuleDocument`
(`ModuleSyncManager.readDocument(at:)`, off the main actor). The file is
copied once into the document's temporary folder, as a plain file whatever a
link pointed at, and that copy is all that is read after: a book's JSON is
decoded and compiled from it, and a `.lamp` is unpacked, digested and
published from it. A file changed in Files while the overwrite question is
open can't be installed or published in place of the one asked about. A
`.lamp`'s copy is streamed to a temporary database with core's
`LampZlib.decompress(fileAt:to:maximumBytes:)` (C1), capped at the plan's
6 GiB, and named by core's identity rules over that file,
`LampPortableModuleInspector.inspect(databaseAt:)` (made public for this, core
be7b114c), with the phone's table-based kind agreeing, so a file declaring a
kind whose tables it lacks is refused before anything is replaced. Its
digest is taken from the copy, streamed. The kind, the duplicate question and the import
all read the document. A document waiting on "already installed, overwrite?"
holds its unpacked database until the answer, and removes it when it is let
go.

- The ID is the one the contents give. A renamed file imports under it, is
  asked about by it, and is published to the library as `<id>.lamp`, not
  under the name it arrived with.
- Ownership is still checked (`validateOwnership`), but without a second
  `quick_check`: the inspection ran one on the same file.
- A `.lamp` that does not unpack (`LampZlib.DecompressionError.invalidData`)
  is not a module's. The screen then tries it as a shared writing, which the
  phone writes as plain JSON or a ZIP under the same extension, as the
  probe's failure did before.
- The duplicate question now finds an installed book, plan or quiz, each
  kept in a table of its own.
- Highlights with no identity (`missingIdentity`) go by the file's name: an
  older phone's export names only its set, which core rightly won't take for
  the module. That is core's own rule for a `.lamp` arriving by sync
  (`inspectRemote`). `validateOwnership` still holds the rows to the name,
  with `quick_check`, since core's inspection didn't finish.
- One question at a time: a file read while another waits on "overwrite?"
  is let go with a message, rather than taking the question's place.
- When the library syncs, the publish reads the copy, mapped, and never
  unpacks it. P2 replaces this with the stripped bytes.

The sync download path (`importRemoteModuleSnapshot`) is unchanged: its body
is already in memory from the server, as the plan leaves it.

A document's folder is named `lamp-module-import-<UUID>`, which the launch
sweep (`TemporaryFileSweeper`) removes, so a copy left by an import the app
was killed during doesn't outlive the next launch.

## Left

- **Two different files holding the same new module ID, opened at once,**
  can both pass the duplicate question before either is installed, so the
  second replaces the first without asking. Both are the same module by ID,
  and opening two such files within the moment one takes to read is rare.

- **A dictionary with `module_meta` and no `module_format`** used to import
  by hand under its file's name, and is now refused as having no identity.
  Core's sync rule refuses the same file (only highlights may go by name in
  a `.lamp`), and nothing writes that layout: core's dictionary compiler
  writes `module_metadata`, which core reads.

- **A renamed notes archive declaring the retired `bible-notes` ID** imports
  under that ID and publishes `Notes/bible-notes.lamp`, which sync skips as a
  retired alias. A file still named `bible-notes.lamp` did the same before
  this change; only the rename is new. Notes archives are seldom shared by
  hand, and mapping the alias means rewriting each entry's owner, as the
  phone's one-time migration (v11) did for the old module; the hand import
  doesn't.

## Rejected

- **Keeping the file name as the ID, with the payload as a check.** It is what
  refused renamed files; the name is the least trustworthy thing about a
  shared file.
- **Caching the unpacked database by URL inside the manager**, so the three
  old calls could stay. Hidden state keyed by a security-scoped URL, with no
  owner to remove the file when the question is cancelled. The document makes
  the owner the screen that asked.
- **Probing the first bytes for the zlib header** instead of unpacking. It
  would still need the unpack for the kind and the ID; one streamed unpack is
  the probe.

## Measured

The footprint test pads a book module with 64 MiB of random bytes, which do
not compress, and samples the process's footprint every millisecond while it
is read. It rose under the 16 MiB bound streamed, and by 65 MiB with the
input read whole (`Data(contentsOf:)` into `LampZlib.decompress(_:to:)`), the
mutation that confirms it bites.

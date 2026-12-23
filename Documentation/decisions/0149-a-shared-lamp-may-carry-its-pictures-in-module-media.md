# 0149. A shared `.lamp` may carry its pictures, in `module_media`

Status: Accepted (core, C3, C4a and C4b of the media-carrying lamp plan,
`../MediaCarryingLampPlan.md`; held by `LampExclusivePlacementTests`,
`LampModuleMediaImportTests` and `LampModuleMediaExportTests`). Amends 0029's
"Picture files live outside the module" and 0095's "One writer".

## Context

A book or commentary with pictures could be shared only as its `.lamp`, and
the pictures reached another library only by sync: `RichModulesPlan.md` kept
"files never inside the `.lamp`". Handing someone ESVSB meant handing them a
module whose 314 pictures they could not see until both were on one server.
The owner asked for a `.lamp` that carries them (2026-12-02), books and
commentaries only, imported on the phone and the Mac and exported from the
Mac.

## Decision

**The table.** A `module_media` table in the module's SQLite, one row per
file: `path` (the file's path in its module's media folder, which is what
sync calls it), `size`, `sha256` (lowercase hex) and `bytes`. Bytes are read
and written by SQLite's incremental blob I/O, 1 MiB at a time, so no file is
ever in memory. Compilers never write it, and `LampModuleCompiledSchema` says
so.

**The invariant.** A `.lamp` in a library or on the server never holds the
table. A `.lamp` being shared may.

**Import** (`LampLibrary.installReporting(from:)`, `LampModuleMedia`). After
0148's unpack and the usual identity checks, a table is checked whole before
anything is written:

- a table, not a view, with a rowid and exactly the four columns, in a UTF-8
  database;
- each row typed text, integer, text, blob;
- a path of at most 1,024 bytes of UTF-8 with no NUL, and a 64-digit
  lowercase digest. Lengths are asked of SQLite (`octet_length`) before
  either is read, so a path of hundreds of megabytes is refused, not loaded;
- `size` at least 1 and equal to `length(bytes)`. Limits (D4, unmeasured):
  512 MiB a file, 4 GiB in all, 20,000 files;
- every path one the module names (`carriablePath`): an image or audio entry
  of its own media, under the path the passes keep it, not a book's web
  address, compared as bytes;
- no two paths one name on a volume that ignores case, and none where
  another's folder goes.

A table that fails any check refuses the file. Then each blob is staged and
its count and digest checked, and the module is stripped: foreign keys off
(dropping a table is a delete first, and a reference `ON DELETE CASCADE`
would take other rows), `DROP TABLE`, `VACUUM INTO`, and packed. The
pictures go in before the database and the module, since a book's have no
folder date for sync to see. Each goes where sync would put it, asking the
functions the passes ask, through `LampExclusivePlacement`: an exclusive
rename, else a link, else a rename once the place is seen empty. Never over
anything. Per file the report says `placed`, `alreadyHere`, or
`leftAlone(otherBytes | notAFile | noPlaceHere)`, and the module installs
either way (owner's D6). `noPlaceHere` covers a path that fits the table but
not this library's folder: the system's 1024 bytes of a path count the
library's own folders, so a path that fit where it was exported from may
not fit here. If the install fails before its database goes in,
it removes only the files it placed and that are still those files. Once the
database is in, its pictures stay with it.

**Kinds.** A table on any kind but a book, commentary or dictionary (added
2026-12-22) is dropped, nothing placed, and the import counts what it
skipped (owner, 2026-12-02): an app from before notes or writings gain
media must still take in their text.

**Export** (`LampLibrary.exportModuleCarryingMedia(moduleID:to:)`, a method
rather than an export format, since the formats are offered for every kind;
`mediaToCarry(moduleID:)` gives its counts without writing). It unpacks the
module's portable file and finds each named file as its reader would.

**The export asks the import's own checks.** They have one home,
`LampLibrary.importable(databaseAt:fallbackID:)`: what the module reads as
(`inspectDatabase`), an ID the library installs, its rows its own, and its
media table. An install asks them of what it is given. An export asks them
of its source first (`exportable`, which adds a kind that places media and
UTF-8 text), and its count asks the same, so the count throws where the
export would. Then the export asks them of the module it has filled, and
requires the same module carrying exactly the files it counted. Last, it
asks what that module reads as once stripped, as an import stores it. Only
then is the file renamed into place. Files are chosen by the importer's
rules (`carriablePath`). Each file is written into a `zeroblob` through one descriptor,
hashed on the way, and refused if its size, date or inode changed meanwhile:
the book pass replaces a picture in place. Its digest goes into a
placeholder in place too: an `UPDATE` rewrites a row, reading all its bytes.
A commentary whose ID is not a plain name carries nothing, since no library
has a place for its pictures. A commentary's folder is asked its spelling once for a scan
(`LampBookMediaFiles.lookUp`), not once per picture (0075). The export runs
off the library's actor, which gives only the module's file and folders, and
it refuses a destination inside the library, where a file holding the table
would take a stored module's place. The result is packed, checked by
a streamed digest, and renamed into place. It counts what it carried and
what it left out: missing, web addresses, and files it cannot carry.
`lamp-module embed-media <module.lamp> <folder> <output.lamp>` does the same
from a folder.

The synthetic of 0148, 400 pictures of 1 MiB now placed, installs in a
median of 725 ms and 6,985 M instructions, peak 29.2 MiB, against 259 ms
carried through unplaced. Release, five runs, at a load of about five.

**0029 and 0095, amended.** 0029's "Picture files live outside the module"
holds for every `.lamp` in a library or on the server; a shared one may
carry them. 0095's "One writer" holds for sync: a commentary's pictures
still reach a Mac from the server only as manifest members. An import is a
second writer, of files sync can carry, and never over one already there.

## Consequences

- A media-carrying module arriving by sync goes through the same install.
  The plan expects the Mac to record the downloaded digest and the next pass
  to republish the stripped module and upload the pictures where absent;
  the Mac's pass tests (M1) are to hold that.
- A book whose ID is an installed book's in another case takes no pictures:
  on a volume that ignores case the two share a folder. That is stricter
  than sync, which shares it. An export carries none for it either.
- Left as rare and low in impact. Another process replaces a picture in the
  microseconds between its placement and the record of its identity, and the
  install then fails before its database goes in: that one picture is
  removed, and sync brings it back. Closing it needs placement to report the
  inode it moved, across volumes too.
- Also left: an export reads each file by its path, checked free of links
  when it was chosen. Another process of the same user swapping one of its
  parent folders for a link meanwhile could have a file of the same size
  read from elsewhere. The reader has the same window, and such a process
  can read those files anyway. Closing it means opening each file relative
  to its folder with `O_NOFOLLOW_ANY`.
- Untested here, on a volume that ignores case: an export of a commentary
  naming one picture in two spellings carries only the first, found or not,
  as an import places only the first (`referencedMedia`).
- Untested, needing a race: the export checks that the module it opened
  off the actor is the one whose folders it was given, in case an install
  of another kind under the same ID landed between the two.
- The space check takes the larger of the volume's capacity for important
  use and its plain capacity: some runners answer the first with 0 (asked by
  the Mac's M1).
- Untested, needing a second volume or a full disk: a linked `Modules` or
  `Databases` on another volume (its target's volume is used), and the free
  space check (the media once, the rest twice).
- The phone's import (P2) is to use these checks through core, not a copy.
- Follow-ups: the install off the library's actor, as the export now is;
  the Mac's pass adopting `LampExclusivePlacement` for its own placements.

## Rejected

- **Applying only the import's limits**, as the plan first said (its 3.3,
  step 4). Three review rounds each found one more file the exporter wrote
  and the installer refused: a module in UTF-16, an ID the library does not
  install, a commentary declared with no commentary tables. Each came from
  the exporter reading a module through other checks than the installer's.
  The fourth fix was not another patch. Fable revised the plan to give the
  checks one home and ask them of the output.
- **Verifying an export by installing it into a throwaway library**, as
  `lamp-module verify` does. That is exact, but it copies and places every
  picture again: twice the disk for up to 4 GiB of media. It stays in the
  tests, on small fixtures: every export there is installed into a second
  library.

- **Chunked rows**, for files over a blob's limit. One row per file holds
  every picture Lamp has (ESVSB's largest is 769 KB); revisit only for a
  file near 1 GB.
- **A ZIP beside the database.** A second format to read, and a module that
  is no longer one SQLite file.
- **Replacing a picture with other bytes.** Sync never updates a media path,
  so the replaced one would differ from every other device with no way to
  converge. A changed picture needs a new name.
- **Refusing a table on a kind not yet handled.** An older app would then
  refuse a newer notes module whole.
- **Checking that bytes are an image or a recording** (D8). Sync applies no
  such check, and the content is the account's own.
- **Taking the case-twin disposition from sync.** Found twice by Codex. The
  first round left it, matching sync. The second took the stricter rule,
  since an imported file comes from anywhere, not from the server.

# 0146. The Mac says what became of a module's media files, and publishes it stripped

Status: Accepted, 2026-12-03. Mac e8deb21f..febf431a on main (on 8ddc4d96), M1 of the media-carrying lamp plan, on core's C4a (core fbdedb93; core's own records for it come with C4b). Codex reviewed it once; its five findings are fixed in the last commit. ( Held by `LibraryAdditionTests`,
`LampSyncLocalWorkTests.amoduleThatFailsToInstallLeavesNoWorkBehind` and the
`module_media` pass tests in `LibrarySyncControllerMediaTests`).

## Context

Core (C4a, fbdedb93) takes in a `.lamp` that carries its own pictures in a
`module_media` table. `LampLibrary.installReporting(from:)` places each file
where sync would, never over anything, stores the module without the table,
and reports each file as placed, already here, or left alone (other bytes,
not a file, no place here), plus a count of files skipped because the kind
places no media. `install(from:)` is the same install, returning only the
module.

The Mac's hand import (`LibraryModel.install`) called `install(from:)`, so a
module's pictures went in and the person was told nothing about them. A
picture kept because another of its name was here (owner, D6) or skipped for
its kind (owner, 2026-12-02) was silent. Three new refusals
(`invalidModuleMedia`, `moduleTooLarge`, `insufficientSpace`) reached the
alert as core's sentence, without the file's name.

## Decision

- **Hand import reports.** `LibraryModel.install` calls `installReporting`
  and counts each report into `LampLibraryAddition.MediaTally`, summed over
  the files chosen together. `installSummary` adds one sentence for each
  outcome that happened: "314 media files added.", "2 media files kept as
  they were (a different file with the same name was already here).", "N
  media files skipped: this kind of module doesn't carry media files in this
  version.", plus "already here", "couldn't be put in place: something else
  is already at that path" and "couldn't be put in place: their paths aren't
  one Lamp writes this module's media to in this library". Each sentence is
  about the files it counts: it never guesses what is in the way, nor says
  the whole module has no folder, since one nested path can be blocked while
  the rest go in. "Media files", not "pictures": a report names each file by
  its path only, so it cannot tell a picture from a recording. A module
  with no table says exactly what it said before.
- **Refusals in words.** `LampLibraryAddition.installFailure(_:file:)` names
  the file. The three new errors, which core raises before writing anything,
  say it wasn't added; the media refusal adds "This file changed nothing in
  your library", scoped to that file, because files chosen before it in the
  same batch did go in. Every other error may come after some writes (the
  database in, the module file not), so it says "Installing “X” couldn't
  finish." with core's sentence, never that nothing was added. A failure
  after a file went in (choosing a plan) is not blamed on that file.
- **Sync install reports to the log, and still returns nil.** The `.module`
  case of `LampSyncMacPassLibrary.install` calls `installReporting`. The
  digest recorded is the one downloaded, so the next pass sees the stored,
  stripped module differ and uploads it over the heavy copy, and the placed
  pictures go up as members (D7). Left-alone and skipped counts go to the
  unified log (`sync`, warning) as media files, counts public and the path
  private. The
  pass does not fail over them: the text is in, and what is here is what the
  next pass publishes. `commentaryMediaPlacement.add(commentary:)` needs
  nothing new: core has placed the commentary's pictures already, and the
  placement lists `Media/Commentaries` again when its date moves.
- **Staging is not work.** `LampSyncLocalWork` reads only named folders,
  never the library root or core's `.lamp-import-staging`, so a module that
  keeps failing to install starts no pass. Pinned by a test, with no code
  change.

## Consequences

- The tests that install a module carrying media successfully are enabled
  only where the temporary volume reports room for it (or reports nothing).
  Core checks free space itself, by
  `volumeAvailableCapacityForImportantUsage`, and takes no probe a test could
  hand in; a restricted runner reported 0 there with 208 GiB free, and the
  installs were refused as `insufficientSpace`. A core seam for the probe
  would make them run everywhere.

- A module dropped on the server with its pictures converges in two passes:
  the first installs it and places the pictures, the second publishes the
  stripped module and the pictures, and a third writes and fetches nothing.
  Pinned for a book and a commentary; a plain module is pinned as stored
  byte for byte and never sent back.
- The message is one sentence per outcome, not per module: with several
  modules chosen at once, counts are summed.

## Left

- **Core places a commentary's pictures by the commentaries installed**, not
  every ID the pass knows of. A server naming `study` while `Study` arrives
  carrying pictures could leave them in a folder the pass then refuses to
  publish; they show here and are reported as not sent (plan, risk 6).
- **The pass says nothing on screen** of a picture left alone at a sync
  install, only in the log.
- **A picture on the server under the same path as one an install kept**
  keeps the local one here; sync never changes a media path.

## Rejected

- **Returning the stored module's digest from the sync install**, so the
  next pass does nothing. The server would keep the heavy copy, and every
  device would download it (D7).
- **Failing the sync install over a picture left alone.** The module would
  be fetched again on every pass, for ever, over a picture D6 keeps.
- **One message per picture.** ESVSB carries 314; counts say what happened.
- **Guessing images from file extensions** to say "pictures". A recording
  or an unusual extension would be miscounted; "media files" is always
  true.

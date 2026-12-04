# 0152. The library places carried media by the phone's steps, and placement names the copy it moved

Status: Accepted, 2026-12-03 (core-55; held by `LampExclusivePlacementTests`,
`LampModuleMediaImportTests` and `LampModuleMediaPreparationTests`). The
follow-up of the media-carrying lamp plan (`../MediaCarryingLampPlan.md`).
Closes the cross-volume rollback left in 0147 and the placement window left
in 0149.

## Context

C4a gave the library its own staging, strip, placement and undo of a
module's carried media (0149). The phone's P2 then made core's steps public
for a caller with its own library, `LampModuleMedia.prepare` and `place`,
with `Placed` for the undo (0147), and fixed in them what the library had
fixed in its own: a path too long for where it goes. Two copies of one
mapping were left, each with a rollback that could take the wrong file:
`Placed` took the identity of the file at its place after the move whenever
the staged copy had been copied from another volume, and the library's
`PlacedFile` took it after the move always.

## Decision

- **One mapping.** `installReporting` runs `prepare`, with the library's own
  free-space policy (`requireSpace`) as `beforeStaging`, then `place`, with
  the library's destinations (`mediaDestination`: where sync would put each
  file). The library's undo is `Placed.removeIfStillHere`. `PlacedFile`,
  `fitsHere` and the library's own placement loop are gone. The library has
  inspected the table already, with the rest of the import's checks
  (`LampLibrary.importable`), so it hands that to an internal `prepare`
  rather than reading the table twice.
- **Placement names the copy it moved.**
  `LampExclusivePlacement.placeIdentifying(staged:at:)` returns, with the
  outcome, the identity (device and inode) of the file it moved in, read just
  before the move, and again after a copy to the destination's volume
  (`EXDEV`). A rename or a link keeps it, so a file another process puts in
  the place in the instant after is never taken for this one, on one volume
  or two. `Placed` is built from it. `place(staged:at:)` stays, answering the
  outcome alone.
- **No `isNameTaken` in the library.** The phone's pass refuses a
  commentary's picture whose name its folder holds in another spelling
  (`mediaNameTaken`), so the phone passes that rule to `place`. The Mac's
  pass has no such rule: through core's `referencedMedia` and
  `LampSyncReferencedMedia` it takes such a file as here, and its reader
  shows it. So the library keeps the placement's answer, the same bytes
  (`alreadyHere`) or other bytes, as the Mac's pass would.

The library now also asks for space for a kind whose table is dropped
unplaced, the rest of the module twice over, as `prepare` asks. It did not
before, and wrote that much anyway.

## Left

- The window between `isStillHere` and the removal stays, as it was.
- The re-read of the identity after a copy to another volume is not tested:
  a test volume's move keeps the inode, so the copy is never a file of its
  own there. The test holds the identity to the copy moved rather than what
  is there after, through the same path with `EXDEV` forced.

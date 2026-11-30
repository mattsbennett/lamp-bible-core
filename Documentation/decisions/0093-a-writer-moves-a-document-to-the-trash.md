# 0093. A writer moves a document to the Trash, recorded as theirs

Status: Accepted, 2026-11-29. Item 4 of `../WritingTabsPlan.md`. Held by
`WorkspaceDocumentTrashTests`.

## Context

The Mac editor had no way to delete one of a writing's files. Sync infers a
deletion: its next pass finds the document gone from the folder
(`WorkspaceFileLedger.noteChanges`) and writes a tombstone
(`recordDocumentDeletions`), so a file trashed and a file removed are alike to
it, and both go on every device. A device that edited the document since keeps
its copy under a kept-copy name.

## Decision

- **To the Trash**, from the tab's menu or the files menu, after a dialog:
  "It will be removed from this writing on all your devices at the next sync.
  The Trash keeps a copy on this Mac." (owner, 2026-11-29). A volume with no
  Trash is an error, and nothing is deleted.
- **Only the writing's own documents** (`WorkspaceTextFileStore.moveToTrash`):
  at the top of the workspace and named as one
  (`LampWritingWorkspaceLayout.isDocumentName`). Never the draft or a file
  Lamp writes for the assistant; never a context file, which sync reads
  missing as nothing and which has its own act; never a link, which would
  leave the file it leads to, and the document would come back.
- **Saved first, through the page's waits.** Once the page's text is in, a
  document with unsaved words is saved as a close saves it, so the file holds
  them and the Trash keeps them. One that will not save (the file changed
  under it, or the write failed) stays, and the window says why. Nothing
  writes the file on the way to the Trash.
- **Out of the editor, then the file.** The document leaves the editor and
  the tab lands on its neighbour in one stretch, and the look at the
  workspace passes over a document on its way out. Otherwise it would find
  the document here with its file gone and record the assistant's removal
  under a turn still running, or find the file with no document and list it
  afresh. The file then goes on the workspace's owner (`WritingWorkspaceFiles`),
  as sync's import runs, so an import that saw it present cannot copy it back
  after it went. If the file changed since it was read, or no longer reads as
  text, or cannot go, it stays: the document comes back and the window says
  why. Nothing of the writer's is lost meanwhile; the file holds it all.
- **Recorded as the writer's** (`WorkspaceDocumentDeletion`): a change the
  file took unseen, as a save records it, then the removal, theirs, under no
  turn, so an undo of a turn running meanwhile is not refused over it. The
  history compacts the save and the removal, two of the writer's edits in a
  row, into one; the Trash holds the words between.
- **Review marks** are left to sync's sweep of a deleted document's record,
  as for an assistant's removal.

## Rejected

- **Removing the file outright.** Sync treats both alike; the Trash adds a
  copy on this Mac.
- **Trashing in one stretch with no await**, the first shape. It kept the
  look from misreading the removal, but ran beside sync's import rather than
  after it (Codex, round 1).
- **Leaving the unsaved words to the history**, also the first shape: the
  real store compacted them away (Codex, round 1).
- **Writing the unsaved words into the file on the way to the Trash**, the
  second shape. Sync's per-document downloads run outside the owner, so one
  could replace them between the write and the move, and a move that failed
  after the editor closed left them in a view that was gone (Codex, rounds 2
  and 3). Saving first gives them the ordinary save's guarantees.
- **Promising that Put Back undoes the deletion everywhere.** Not traced
  through a whole pass, so the dialog does not say it.

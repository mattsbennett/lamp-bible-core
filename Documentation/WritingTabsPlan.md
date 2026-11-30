# Writing tabs: close, delete, open, and conflicts answered

The plan for the Mac writing editor's document tabs, from the owner's
request of 2026-11-29: delete the writing's Markdown files, from a tab's
menu and somewhere more obvious; close tabs; an open menu that lists the
writing's files rather than only a Finder panel (the panel and Reveal in
Finder stay, lower down); and a way to answer the "changed outside Lamp"
warning a tab shows. Planned by Fable, checked against the code, and built
under `lamp-change-workflow`.

## What the code did before

- Every companion file in the workspace (`DevotionalAgentWorkspaceFiles.companions`)
  was a tab, put back by the 700 ms look at the workspace, so only a file
  opened by hand through the panel could be closed. Main Prose could not.
- There was no delete.
- A conflict was answered only from two mini buttons in the status bar,
  shown while its tab was in front, one of them saying "Agent" whatever
  changed the file. The tab's orange mark explained nothing. A conflict
  whose words came to match the file's was never cleared: the document was
  clean, so no save ran.
- Answering a removal closed the tab at once, without waiting for the
  page's unreported typing (record 0067's waits).
- ⌘W was the system Close: it closed the window.

## The owner's answers

1. A closed companion file an assistant rewrites stays closed, and is marked
   in the open menu.
2. The delete dialog says: "Move “Outline” to the Trash? It will be removed
   from this writing on all your devices at the next sync. The Trash keeps a
   copy on this Mac."
3. ⌘W closes the tab in front, Main Prose included; on the last tab it
   closes the window, as Safari does. No empty editor.
4. An assistant draft into Main Prose while its tab is closed reopens it.
5. Closed companion tabs are remembered per writing on this Mac, however
   they were closed. Main Prose is always shown when a writing opens.

## Items

1. **Conflicts.** `WorkspaceConflictSettling` clears a conflict whose words
   match the file's once the page's text is in (read first, as
   `.readPageFirst` does: a conflict is also flagged ahead of typing the
   page has not reported). `WorkspaceConflictWording` says it in one place,
   naming the other version by where it is, on disk. A bar over the
   document and the tab's menu answer it, through `answerConflict`, which
   waits for the page's text as a close does. The status bar's buttons are
   gone; its note stays.
2. **Open menu.** One builder for the tab bar's trailing menu and the
   toolbar's Workspace menu: Main Prose and every tracked document by tab
   name, open or closed, marked if changed while closed; New Markdown
   File…; Move to Trash… (item 4); Open Other File… and Reveal Workspace in
   Finder.
3. **Close companion tabs.** A closed tab is hidden, not dropped: the
   document stays in `workspaceDocuments`, so history, an agent turn's undo
   refusal, review marks, chat link names and autosave keep working. The
   closed set is kept per writing in `UserDefaults`. A dirty document saves
   on close; one dirty, in conflict, in error or selected is always shown.
   A closed tab lands the editor on its neighbour.
4. **Move to Trash.** Only the writing's own documents (not context files,
   which sync by their own act). Through the same waits, then in one stretch
   with no await: trash, drop the document, record the writer's unsaved
   words and the removal as theirs. Sync infers the deletion and tombstones
   it (`recordDocumentDeletions`).
5. **Main Prose closes like a tab** while another tab is shown; not
   remembered.
6. **⌘W** closes the tab in front while more than one is shown, and the
   window otherwise: a Close Tab command fed by a focused scene value,
   present only while more than one tab is shown. Built; not yet checked in
   a running app, which needs the editor window focused. Owed: a hand check.

## Review

Codex round 1 (P1, two P2s, four P3s), round 2 (three P1s, three P2s, a P3)
and round 3 (two P1s, two P2s) were fixed, apart from the two edge cases
below. Rounds 1 to 3 kept finding races in how the delete kept the writer's
unsaved words, so round 3 changed its shape rather than patching it: the
document is saved first and the delete never writes the file (record 0093).
Round 4 found no P0 or P1: four rare P2s, of which three were fixed (autosave
resumes when a conflict clears, the panel will not reopen a file on its way
to the Trash, quitting waits for a move and its record) and one is left
below. By the workflow's step 4 the loop closes there, with the checks
passing after the last fix.

## Edge cases left, with why

- **A stalled page before a delete.** If the visual page stops answering,
  its read is given up on after two seconds and the delete goes ahead, so
  typing it never reported (at most its last 300 ms) is not saved before the
  file goes to the Trash. Trigger: a web process that hangs at the moment of deleting. Kept:
  it is the stalled-page cost record 0067 accepts for every way out, and the
  writer is deleting the document.
- **A sync download of the same document as it is trashed.** A per-document
  download (`LampSyncMacPassLibrary.takeInDocument`) checks for a local
  deletion and installs outside `WritingWorkspaceFiles`, so one that checked
  just before the move can put the file back, and the deletion does not
  propagate. Trigger: a pass downloading that very document in the same
  moments. Impact: the file reappears, nothing is lost, and deleting it
  again works. Kept: it is sync's existing coordination for any removal,
  the assistant's or Finder's, not something this change opens.

- **A new note filled and trashed within the compaction window.** Its save
  and its removal are two of the writer's edits in a row, so the revision
  compactor merges them into one from empty to empty, which the history
  leaves out. Trigger: a document created empty, written and deleted before
  its revisions are compacted apart. Impact: the history has no trace of it;
  the Trash holds the file. Kept: the history's compaction rule is not this
  change's, and nothing is lost.

## Left for later

- Compare the two versions of a conflict. The file's version is already in
  the document's history when the conflict shows.
- Put Back from the Trash after a sync pass is not traced through a whole
  pass; the dialog does not promise it undoes the deletion everywhere.

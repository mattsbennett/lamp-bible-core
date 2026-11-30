# 0091. A writing file's conflict is answered where the file is, and settles itself

Status: Accepted, 2026-11-29. Item 1 of `../WritingTabsPlan.md`. Held by
`WorkspaceConflictTests`.

## Context

A companion file changed on disk while its tab held unsaved edits is kept
beside them as a conflict (`WorkspaceDiskChange.conflict`). The Mac editor
marked the tab with an orange triangle that explained nothing, and answered
the conflict only from two mini buttons in the status bar, shown while that
tab was in front: the owner asked how a writer resolves or dismisses it. One
button said "Use Agent Version", though the other version can come from any
app, or from a sync pass bringing the writer's own phone edit.

A conflict could also stand with nothing to choose: after one, the document's
saved text is the file's, so if the writer's words came to match the file's
the document was clean, no save ran, and nothing cleared the flag.

Answering a removal closed the tab at once, without waiting for the page's
unreported typing (0067's waits).

## Decision

- **Answered where it is.** A bar over the document says what happened and
  offers both answers; the tab's menu offers them for any tab; the triangle's
  help says what it means. The status bar keeps its note, not its buttons.
- **Named by where the other version is: on disk.** "This file changed on
  disk while you had unsaved edits", "Use the File’s Version", "Keep Mine";
  for a removal, "Close Tab" and "Keep It". One `WorkspaceConflictWording`
  says it for every surface.
- **Through the page's waits.** `answerConflict` waits for the page's text as
  a close does (`afterPageText`, then the read-back), so the writer's last
  words are filed in the history before the file's version is taken, or
  written when theirs is kept.
- **Only the conflict shown.** One that changed while the page was read —
  the file changed again, or went — is left for the writer to answer, so
  "Use the File’s Version" never turns into closing the tab (Codex, round 1).
- **Settles once the words match, after the page is read.** A look that finds
  the file unchanged clears a conflict whose words match the document's
  (`WorkspaceConflictSettling`), but only with the page's text in: a conflict
  is also flagged ahead of typing the page has not reported
  (`giveTakenTextToThePage`), so that no save writes it over the file unasked.
  A removal does not settle by words.

## Rejected

- **Clearing on matching words at the 700 ms look.** It would take the flag
  away before the page reported the typing it was raised for.
- **A Compare view.** The file's version is in the document's history by the
  time the conflict shows. Left for later.

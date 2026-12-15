# 0181. An installed copy's date is set when it arrives, counts only as a choice no source has agreed, and is kept when the copy is made editable

A download's arrival says nothing about when the reader chose it, as with
[skill files](0049-a-readers-skill-is-deleted-everywhere.md). A hand install
takes the time of the choice. Downloads and portable restores take the epoch.
One function decides whether that time counts for both gathering and making
a module editable because the two decisions diverged when made separately.

## Considered options

- Checking only the active source would let an old download's arrival time
  bring a deleted module back after a source switch.
- A separate store of install times would have to stay in step with every
  archive replacement and removal.
- Making a module editable used to keep every item whatever the copy's date.
  We dropped this because a deleted module that came back by download
  returned whole on every device, while a hand re-install could lose its
  date and be deleted again.
- Comparing the pick with each deletion exactly would lose a re-install
  to another device's fast clock. The Mac normally makes a pick editable
  at once, when the library already knows the deletions it has to undo.

## Consequences

- The epoch never counts. A hand pick counts when the reader removed that
  path here and the removal is still queued. The agreed copy is already
  gone, even before the pass forgets the path at every source.
- Otherwise the records must be readable and no source may have agreed
  those bytes at that path. A record without a digest cannot establish
  a change at the active source. Outside a pass, with no active source,
  any such record leaves the copy undated.
- Missing or unreadable records leave every other install undated for
  that pass. A hand pick on a library with no records file is undated
  for item deletions as well as for a path tombstone. This keeps a lost
  history from turning an old download into a choice.
- A [choice made editable](0182-a-notes-or-writing-module-is-edited-as-rows-beside-the-collections-unless-its-file-says-it-is-read-only.md)
  keeps every item and records each present at the later of the pick and
  the item's own second, raised just past any deletion the ledger already
  holds. Even a deletion made elsewhere after the pick is undone if it
  arrives before conversion. The reader has to delete the item again.
- An undated copy is merged under the ledger and records nothing, so a
  deletion made since a backup still wins. A picked module with no items
  carries no pick date once editable.
- A crash between carrying out a deletion and saving the records can
  leave the same bytes looking agreed until a pass forgets the record.
- On the Mac, install stamps the choice. On iOS, install keeps the source
  file's date because the phone dates its private copy first. A client
  keeping its own records supplies pick times by module ID at adoption.
- Core clears old arrival dates on agreed archives once. The phone's own
  pass still checks only the active source and has no such migration.

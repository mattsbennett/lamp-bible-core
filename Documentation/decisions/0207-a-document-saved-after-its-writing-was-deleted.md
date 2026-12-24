# 0207. A document saved after its writing was deleted elsewhere brings the writing back

A writing deleted on one device took with it a document the person was still
working on, offline, on another. The newer words went from both devices and
the server. A text edit at the same moment survives, because it records the
writing as present after the deletion. A person's save of a document beside
the writing now records the same thing: the writing's ledger entry takes the
time of the save, and is never moved past a deletion. A save earlier than the
row already vouches for adds nothing, so recording one never deletes a
writing that would have stayed. No new field syncs, and a build from before
this reads it as a text save.

A module deleted elsewhere is weighed by the last save of anything in it.
Such a save changes no row, so the removal reads that time again before it
commits, and leaves the module to the next pass if it has moved.

Only the person's own save counts. Each writer has to be told whose save it
is, and one that isn't told records nothing: an agent's write, a download, a
copy sync keeps, a move, an import, a restored library, a changed file date.

The save is recorded before the bytes are written and again after them,
inside the file's lock. The first lets a deletion arriving between the two
leave the writing alone. The second is for whoever looked for the file before
it was there, and its answer is the one that holds. The bytes never wait on
either: if the library can't be told, they are written, and the app hears so.
A write that fails after its first record can bring a writing back for
nothing, which the person can delete again. Losing words is the worse mistake.

If the row has already gone, only an editor still holding the text can put the
writing back. Until it does, this device keeps the files. A sweep asks again,
in the transaction that covers each removal, since a save can come after it
has read who owns the files. It asks once more as it ends and as its removals
are published, for the files only the server has. The device must also know
that the writing wasn't deleted here. The ledger can't say: it holds one time
for a deletion, whichever device made it. So the user database keeps
`absent_writings`, a list of the writings whose rows have gone, each with
where its last deletion was made and any save still waiting. It never syncs
and holds no words. A module deleted here marks every writing it ever held
that is still absent, so a module made again under its ID is not given their
text. A writing the person deletes here after another device's deletion took
its row is marked too, and a save already waiting stops waiting, since theirs
is the last word. The ledger doesn't change: only a row removed here may
delete one elsewhere. Core refuses to put a marked writing back, or to recover
it under a new ID, in the transaction that would write it.

A writing recovered under a new ID takes its files with it, and a document
can be saved beside the old one while they move. Whether anything is still
owed is read from the old folder, in the write transaction that would end the
wait, and never worked out from times. The move is done only once that look
finds nothing. Each pass looks too, for a wait no move will end: a write that
failed, or a document since removed. A save's second record takes the same
write lock, so it comes before the look, which then sees the file, or after
it, and the save waits again. Where the library remembers the new ID (0208),
the next pass journals another move for such a save. An editor open on the old
ID holds up the move, not the journal. If the writing it names is deleted
before the move is made, the move is dropped and the document goes to the last
writing still kept from that ID, or stays where it is.

The writing the document moves to takes the time of the save, in the
transaction that ends the wait. A deletion of it made earlier on another
device, and heard of later, would otherwise take the document.

## Considered options

- **Compare when a save was made with when the files moved.** The move lists a
  folder once, and a save can be recorded late, so no pair of times says which
  documents it took. Every rule tried lost one in some order.
- **Compare file dates with the deletion.** A download, a copy or a move
  changes a file's date, and would undo a deletion the person meant.
- **A file listing saves not yet in the ledger**, withdrawn when a write
  fails. It survives a crash between the two steps, but needs digests to tell
  whether the bytes stayed, and must be cleared in step with an erase in the
  database. Recording first closes the same gap with one transaction.
- **Say in the ledger which device deleted.** Every device would carry a fact
  only one of them uses, and an older build drops the field.
- **Keep the removed text aside** so a writing can return with no editor open.
  Lamp's erase overwrites deleted words on purpose.

## Consequences

- Where the app closes before the text goes back, the writing can't return:
  no device has its text. Its files stay on the device that saved them,
  unseen, and rejoin the writing if its row ever comes back.
- A device whose clock runs behind the deleting one's can still lose a save,
  as it can lose a text edit.
- Saving only a review mark does not count, and a document saved before the
  deletion and never sent goes with the writing.
- An erase that keeps the ledger marks every writing it takes, and every one
  already absent, as deleted here, so an editor left open can't put erased
  words back. One that takes the ledger empties the list with it. An app that
  makes such an erase must close its editors first.
- Deletions made before this table existed have no record of where they were
  made, and are taken to be another device's.

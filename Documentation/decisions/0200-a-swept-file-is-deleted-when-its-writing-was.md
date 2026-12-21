# 0200. A swept file is deleted when its writing was

A writing can survive a deletion on another device while its unchanged
documents, review marks and decks disappear. Date a sweep by the writing's
ledger deletion, advanced one millisecond past the file's last manifest
write if necessary. A device still holding the row after applying the
ledger uses the same bound on every gather and offers its files one
millisecond past any covered tombstone, keeping a later save.

Both dates only advance when devices merge. A sweep publishes the ledger
it read, so the survivor can always recognise the sweep, even when an
upload landed after the writing was deleted. Module cleanup leaves
tracked documents for the workspace sweep. It clears their baseline
before unlinking so the next inventory sees no new deletion. A pass
carrying a document removal also refreshes the writing ledger in case
the writing went during inventory.
The deck ledger already dates a sweep no later than the writing's
deletion. The deck plan needs the same protection as the file plan
because it runs first.

## Considered options

- A one-pass keep needed a durable record. Three reviews found that a
  refused upload could outlast it, a fast sweeper could exceed its date,
  and a failed pass could leave another device free to sweep after the
  first gather. Even a successful put-back could be followed by a deck
  deletion or a queued document removal from an unfinished pass.
- A manifest tag would distinguish a sweep from a separate deletion.
  An older writer drops unknown fields when re-encoding the manifest,
  and an older sweeper can replace the tagged deletion with a later one.
- Delaying the sweep leaves files without an owner and gives no deadline
  by which an offline library must have returned.

## Consequences

- Deleting a module writing while sync is off leaves tracked documents
  on disk until the next pass sweeps them. A writing created with the
  same ID before that sweep inherits the documents.
- Until every device updates, an older document or marks sweep can use
  its own clock and take unchanged files. A removal already queued by
  an unfinished older sweep can still publish once after upgrade.
  Decks already use the writing's time on older builds.
- A pass that sweeps a deck can advance the path deletion past a late
  upload. After a direct Mac sweep or a failed pass, the deck ledger
  has only a deck ID and a date capped at the sweep time. A later
  upload can bring it back. Advancing every such deletion would also
  remove decks saved again after an independent deletion.
- A document or deck deleted separately before the writing went can
  return once from a device that never applied that deletion, however
  long it was away.
- A reader can delete a document after the writing went elsewhere but
  before this device learns of it. If inventory has yet to notice the
  missing document, the sweep clears its baseline and dates the removal
  by the writing. A survivor can put the document back once.
- Even after the writing is put back, a slower clock can date a document
  deletion at or before the writing's deletion. A survivor can then
  restore the document once.
- In a writing that survived a deletion, a document deleted exactly
  one millisecond past its write can also return once. This can happen
  during upload and can recur while the deleting clock stays behind.
- The fortnight for retrying a failed server removal and the 180 days
  before pruning run from the stamped deletion. A late sweep can have
  no retry left, leaving a file on the server if removal fails.
- Until the phone claims sync, its own pass gives surviving writings
  no protection against sweeps. As before, a sweep can take unchanged
  files even when the phone keeps the writing.
- Backup restore and the phone's deck plans use dates on disk. If the
  library pass could raise a deck's date only in memory, a later plan
  can still remove the deck.
- Files held only by sweepers are lost. A kept deck that was never
  uploaded again may stay hidden on the phone because its separate
  pull compares the server date with the deck deletion.

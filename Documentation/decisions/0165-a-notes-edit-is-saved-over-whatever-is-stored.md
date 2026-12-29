# 0165. A note's edit is saved over whatever is stored

A verse note was dated by the clock alone, as writings were before record
0162. An edit of a note synced from a device whose clock is fast went in
older than the copy it replaced, so that device kept its copy at the merge
and the edit was lost. A deletion of such a note fell inside its second,
which the ledger reads as before the save, so the note came back everywhere.

Now a note saved or deleted here takes the writing's stamp
(`LampPersonalSaveStamp`): a save comes in a later second than the stored
copy and any deletion of it, and is recorded present at that time; a
deletion comes after the save it removes. A note kept with its own time (a
test's, or a choice core still dates itself) is recorded present at that
time, or now if later.

Unlike a writing's edit, a note's is not checked against a copy it holds:
it is saved over whatever is stored (`saveHeld` holding nothing). When this
was decided nothing on either app held a note's unsaved edit, and a verse
holds one note, so an edit refused over a newer copy would have had nowhere
to go: a writing keeps its edits beside the newer copy as a copy of their
own, which a note can't.

The Mac now keeps a note's draft, so the save it makes by itself when a tab
or window closes is checked ([0204](0204-an-automatic-note-save-is-checked.md)).
The iPhone won't move a note onto one its editor didn't show there, or delete
one that changed after the editor read it, and it joins edits made in two of its
own panes. Every other save of a note still works as described here.

## Considered options

- **Check the held copy and refuse over a newer one**, as a writing's editor
  does. The refused edit is lost unless the editor keeps it somewhere, and
  there is no second note on a verse to keep it in.
- **Save over whatever is stored** (chosen). An edit over a newer synced
  note replaces it without a word, as it did before; with the stamp, that
  edit now wins on every device, not only the one that made it.

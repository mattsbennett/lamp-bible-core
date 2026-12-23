# 0204. An automatic note save is checked

The Mac saves an unsaved note by itself when its tab or window closes, or
Lamp quits (the owner's choice, 2026-12-22). Nobody is looking at the note at
that moment. An ordinary save would then write over a copy another device
sent since the draft was loaded, or delete a note whose text had been
cleared, and sync would carry either to every device.

So an automatic save writes only over the note the draft was loaded from,
and a blank one does nothing. Core reads, compares and writes in one database
transaction, because an agent's process writes the same file. A refused edit
goes back to the Mac, which still has the draft. A tab or window then stays
open. Quitting asks, and a reader who keeps their words replaces the version
they were asked about, and no later one.

The comparison is of what the note says: title, text, verse references,
footnotes and media. The modified time doesn't count. A sync can date the
same words again, and refusing then would report a change nobody can see.

If the stored note already says what the edit says, the save succeeds without
writing. Dating it again could beat a real edit made on another device.

Where the draft's module has been deleted, the draft goes to My Notes
([0184](0184-items-a-deleted-modules-last-agreed-copy-never-held-are-kept-in-my-notes-or-my-writing.md)).
Sync may have rescued a newer note there than the draft was over. So the Mac
names the version the draft held, and the draft replaces the rescued copy
only when My Notes still says what rescuing that version would have written.
Otherwise the draft goes under what is there. Both are kept, so nobody is
asked, and this holds for a Save the reader chooses too. The version a chosen
Save names is the last one the draft was told of, since the reader has been
told that Save replaces it.

Apart from that recovery, this settles only the save the Mac makes by itself. A Save the reader chooses
still writes over whatever is stored
([0165](0165-a-notes-edit-is-saved-over-whatever-is-stored.md)). Whether it
should stop once when the note has changed is still open with the owner.

## Considered options

- **Compare modified times**, as a writing's held save does. It is cheaper,
  but it refuses a note that was only dated again, and it misses two
  different notes dated in the same second.
- **Tell a rescue of the held version by its save time**, which the rescue
  records. It has the same faults.
- **Check in the Mac before an ordinary save.** Another process could write
  between the check and the save.
- **Check every note save.** That would settle the reader's own Save without
  the owner. It would also change the iPhone, which works out a chapter's
  edits from the notes it loaded and saves them together.

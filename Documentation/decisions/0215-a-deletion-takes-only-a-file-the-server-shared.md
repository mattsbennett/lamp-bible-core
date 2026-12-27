# 0215. A server's deletion takes only a file it shared with this device

A server keeps a tombstone for 180 days, and it names a path. A book imported
by hand can have the path of one that another library deleted, and Lamp used to
take it for that one and delete it, though the two had never met. So a
tombstone now takes a file here only if this device's file records, as they were
when the pass began, say that this server and account gave it a file at that path or
took one from it. Any other stays, goes up, and is recorded after the
deletion. From then on it is shared, and the next deletion takes it.

This is every kind of whole file: a book or other module, a highlight set, a
source, a document, marks, a skill's files and a presentation's pictures. A
presentation is asked the same through the record of its own deletions (0212).
The pictures of notes and writings go by what still names them.

A record counts with a revision or a digest alone, since a server can answer
without a revision. An upload counts once the bundle has named it, and so does
the same file found there. Until then a deletion the bundle carries would take
it, and where a revision is a digest of the bytes, the file sent would be taken
for the one that was deleted.

Where the records can't say, the file comes back once rather than being lost.
That is so when they are missing, unreadable or another account's, after a
library is restored from a backup, and at a new address of the same server. An
upload cut off before it was named also comes back once, if another device named
it and then deleted it before this one returned, and so can an edit cut off the
same way on a server that gives no revisions.

A file that came from one server also goes to another that deleted its own.
A device that uses two servers by turns therefore brings a book deleted at one
back from the other, each time it is deleted, until it is deleted on that
device or at both. Presentations do the same.

A kept file is recorded a moment after the deletion. If this device's clock is
behind that, a book, source, skill, highlight set or presentation's picture
deleted here before the clock catches up comes back.

A kept picture isn't sent while the server still has a different one under its
name. Pictures are never written over, so the pass says so each time instead.

Some deletions don't say which copy they were of, so the copy on the server can
be newer than the deletion. A kept file that differs from it is not sent over
it. Notes, writings, highlights, marks and documents are merged with it, and the
merge is sent. A book, source or skill's file is left as it is, there and here,
and the pass says so. The exception is a copy there that this device sent
itself, in a pass cut off before it was named: if the file is changed here
before the next pass, the changed one replaces it.

A kept file is sent even where the deleted copy is still there with the same
bytes. A server that answers a write with no revision, and makes its revisions
from the bytes, then looks as if it hadn't taken it, so Lamp sends the file
again each pass and says so, until the deleted copy is cleared away.

Two highlight sets here can have one file name, or names that differ only in how
an accented letter is encoded. Where both are still there when a pass looks for
deletions, nothing says which of them one was of, so it takes neither. The pass
says so, and syncs neither until one is deleted or the deletion is forgotten.
Renaming a set doesn't change its file's name.

A kept module whose name differs from the deleted one's only in how an accented
letter is encoded goes up under the deleted one's spelling. Other devices refuse
it and say so, and a later deletion of it, here or elsewhere, may not reach the
other. A kept source spelled so can come back after a later deletion of it
elsewhere, since the records still have the deleted one's spelling.

A server can refuse for more than 14 days to delete a source or document that
was deleted. Lamp then stops asking, and a kept file of that name isn't sent
until the deletion is forgotten.

## Considered options

- **Go by the file's date.** It was so before. A date says when a file was
  put here, not whose it is, and a file picked before the deletion was lost.
- **Keep a file whose bytes differ from the recorded ones.** A module that is
  exported anew differs without anybody having changed it, so deletions stopped
  reaching other devices.
- **Take a file that any server is known to have shared.** A change of server
  then deleted what the new one had never seen.
- **Give each server an identity,** so that a new address is known for the same
  one. It adds to a format older builds read, to save one return.

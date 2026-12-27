# 0216. A deleted writing's folder goes to the Trash after 30 counted days

A deleted writing left its workspace on the Mac for good: sources, chats and
saved versions that nothing in Lamp shows any more. The Mac now moves that
folder to the Trash by itself, once 30 days have been counted on which it found
nobody with the writing (0212 says at which servers). It asks nothing and offers no
button. The delete warning says what will happen, and a person hears of it
again only if the move fails.

Lamp deletes nothing and copies nothing. It asks macOS once to move the folder
to the Trash of the disk it is on. Apple doesn't say what that does on a disk
without one, so Lamp first asks for that Trash. If the disk can't have one the
folder stays, and Lamp says so. From the Trash a folder can be put back by hand.

The days are one folder's, known by its number on the disk. One put back, or
another in its place, starts from 0, because someone may have wanted it. That
the folder went is written down before the move, so this holds if Lamp is
stopped in between, or can't see afterwards whether the folder went. A folder
that has gone keeps its days, since the server's copies are still there. On a
disk whose numbers can't tell two folders apart, nothing is moved.

A day counts for a folder when all that bears on it could be read, though
another folder's own list couldn't be. The move needs more: a check that could
read everything.

Only this Mac's copy goes. The server keeps its copies, and Lamp doesn't clear
them up. They are neither counted nor fetched, and if the writing comes back
they come down again. What never went to a server is then only in the Trash.

The move is made in the one check of the day that read everything afresh,
while it still holds the lock that keeps new writings out. A list of folders
to remove, acted on later, would be out of date by then: an editor can put a
writing back at any moment. So who uses the writing is asked again for each
folder, on the main actor, where an editor, a chat or an import says so before
it begins. The move is made before that actor is let go. This is the one
change to a workspace made outside the actor that owns their files. Going back
to that actor would leave a gap between the answer and the move.

Anything that can't be told keeps the folder: an answer about use, a row, the
way to the folder, or a presentation that can't be read. A presentation can
outlive its writing, and its pages may be drawn from files in the folder, so
it keeps the folder for as long as it exists. The copy here speaks for the
server's only where the two agree. One that is only on the server, newer there
or not yet named by the server's own list could be of any writing, so it keeps
every folder. So does a file of writings the list doesn't name in that version,
because the deleted one can be back in it. A shared folder's listing doesn't say
which version of a file it has, so each of these files is asked about by itself.
That is done last, when nothing else keeps a folder, and once a day.

A server that hasn't said this today hasn't counted its last day, even if it had
before and is still being asked. Otherwise the check at another server, which
can't see what this one has, would go by it. While there is more than one version
of the server's list, no folder goes at all: the other one can say that the
writing is back. That is asked again at the very end.

If every check is more than 31 days after the one before, a server that was left
is never given up (0212), so the folder stays. That is accepted.

A source can be only on the server, let go to save space. It doesn't keep the
folder. It won't be in the Trash and stays on the server, and the delete
warning says so, with how many there are. The folder's own list is what kept
Lamp to that server, so once the folder has gone the person can sync elsewhere.
One they asked to have back does keep the folder until it is here. The request
is in the folder's list alone, so a list that can't be read, or that changed
since the check, keeps it too.

A move that fails isn't tried again that day, at any server.

Once the folder is gone, its files look like any the Mac has yet to fetch. They
are left alone because the writing is recorded as deleted. When something is in
use and can't be named, that rule is off, so that whatever it is goes on
syncing. A pass then still fetches nothing that a deleted writing's folder
lacks here, unless that writing is one known to be open.

Some deletions on the server don't say which copy they were of. In a deleted
writing's folder such a deletion clears no source or chat away, because the copy
there can be another device's, put there since. While the folder was here, its
own file kept a pass from clearing that one away.

## Considered options

- **Delete the folder.** A mistake in the counting would lose what no server
  has.
- **Show the folders in Settings and let a person remove them.** It was built
  and taken out. The person has no way to judge the list, and Lamp does.
- **Remove the server's copies too.** Two designs were built and given up, one
  in a single pass and one that recorded the deletions a day before it made
  them. Both let a file go on an answer that had gone stale: whoever says that a
  file may go speaks before the request is on its way, and another device can
  bring the writing back in between. A move to the Trash can be undone and a
  deletion on the server can't, so the copies stay until a design closes that
  gap.
- **Let the folder go though a presentation is made from it.** The
  presentation's own pages would then be blank or out of date.

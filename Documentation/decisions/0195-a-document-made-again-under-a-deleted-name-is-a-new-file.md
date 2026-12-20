# 0195. A document made again under a deleted name is a new file

A queued deletion tells us the writer removed the agreed copy. If the name
is here again, even identical words belong to a new file. Treating them as
the old copy would let an edit or deletion elsewhere erase them. Keep the
queue entry until the pass succeeds so a retry knows this too. A rescue
queues the original before moving it, so a pending move can still hold
the old file under that name.

A download also gets a fresh date. Trusting every date would bring back
deleted documents, so only a queued deletion here or bytes different from
the last agreement give a document a save date. With unreadable records,
only the queued deletion tells us the document was made again. A save
after the deletion elsewhere takes the name back. An earlier one survives
under a copy’s name even if the clock was slow.

The document brings its local marks back with it, even if someone deleted
those marks elsewhere. A later unsent change to the marks keeps its own
date when the records show the change. If the old marks were deleted here,
their queued deletion stands so the new file cannot fetch them. If the
library holds a document written after that request, cancel it because
the later edit keeps the name and its marks. Marks still here also cancel
the request because a move can stop after queuing it.

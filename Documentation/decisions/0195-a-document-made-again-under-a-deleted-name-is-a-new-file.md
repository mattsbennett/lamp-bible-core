# 0195. A document made again under a deleted name is a new file

A queued deletion tells us the writer removed the agreed copy. If the name
is here again, even identical words belong to a new file. Treating them as
the old copy would let an edit or deletion elsewhere erase them. Keep the
queue entry until the pass succeeds so a retry knows this too.

A download also gets a fresh date. Trusting every date would bring back
deleted documents, so only a queued deletion here or bytes different from
the last agreement give a document a save date. A save after the deletion
elsewhere takes the name back. An earlier one survives under a copy’s name
even if the clock was slow.

The document brings its marks back with it, even if someone deleted those
marks separately. A later unsent change to the marks keeps its own date.

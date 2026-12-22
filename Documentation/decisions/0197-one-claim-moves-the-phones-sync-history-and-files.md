# 0197. One claim moves the phone’s sync history and files

A pass that sees the agreements before the pictures arrive can fetch the
pictures again. Without the history from other sources, it can mistake a
download for a reader’s [choice](0187-a-client-hands-core-its-records-never-a-pick-time.md)
after a provider switch.

Once all nine collections have moved, the phone takes the pass gate.
It copies writing documents, review marks and module pictures into the
library and saves the records for every source. One `sync` claim in
`usermodules.db` lets core’s pass run and selects the new folders
together. If an editor has already taken the old folders, the move waits
for another launch so the editor can safely save there.

Keeping the originals costs space. It leaves the old store and its folders
usable until commit. A retry can reuse copies that match in size and
content, but must rebuild the records even if the last row has gone. After
commit the old sync tables are frozen. If the library records are
unreadable, the phone stops sync. Going back to the old records would lose
agreements made since the move.

The records file can be complete before the claim commits. It cannot
prove ownership. The phone writes `.lamp-phone-library` only after commit.
A writable open can restore the marker from the claim or restore all ten
claims from the marker, even in a replacement database. If both proofs
are lost, the phone has to convert again before it can sync. It can take
back personal data already in the library if the old store holds none. A
read-only module it can’t prove it moved pauses that kind.

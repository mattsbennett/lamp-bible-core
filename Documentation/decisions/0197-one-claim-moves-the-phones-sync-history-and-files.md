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
prove ownership. The phone writes `.lamp-phone-library` only after
commit. The marker then decides by itself that the old database stays
closed, so nothing shows or changes its frozen rows. It is only read,
for the removals still to be handed to core, the date of the claim and,
in a wipe, whose an item set aside is. If the marker is lost, the next
open writes it again from the claim. A finished wipe removes the old
database too, unless something the wipe should have taken is still
there. The next wipe then needs that date and those owners.

Without a wipe the old database and its folders go by themselves, at a
launch after fifty good passes with nothing amiss. Those passes show that
the new sync works, not that every word reached the library, so every
personal row is first copied to Set Aside and read back. From then on the
marker is the only proof of the claims.

With neither proof, the phone has to convert again before it can sync. It
claims a kind as the library has it if the old store holds none of it.
Otherwise whatever this move didn’t put in the library stays there. A
module whose place is taken goes to Set Aside, and so does a whole
personal kind if the library already has notes, writing or highlights of its
own in it.

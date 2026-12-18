# 0179. A later local pick wins over an installed module’s manifest write

Always taking the server copy on the Mac could undo a reader’s later hand install when both copies changed. In answer to stage 6 question 4, the owner chose to compare the time of the pick with the time of the server’s last write. Module versions play no part. A delayed upload can beat an intervening pick.

Core offers the local archive for conditional upload only when the pick strictly follows a live member’s write and the fetched revision names that same write. If the server has moved on, the pass takes the fetched copy. A tie, an undated copy or a missing write also leaves the server copy in place. Device clocks can change the winner.

## Consequences

On a new library with readable records but no entries, a hand import whose bytes differ from the server’s and whose pick comes after the server’s last write replaces the server copy everywhere, even if the reader imported an older version. Unless a removal is still queued here, a missing or unreadable records file leaves the copy undated for that pass, as in [0187](0187-a-client-hands-core-its-records-never-a-pick-time.md).

The phone’s pass dates notes modules through core and checks only the active source for its six read-only kinds. Outside that queued removal, core leaves a copy undated if any source agreed its digest at that path, even after a touch or a fresh pick of identical bytes. After a provider switch, the server copy can therefore win where the phone’s local pick used to win.

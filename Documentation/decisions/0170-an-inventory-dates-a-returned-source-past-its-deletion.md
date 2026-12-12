# 0170. An inventory dates a returned source past its deletion

A writer can remove a map and put it back before the first sync, still
linked to an object whose date predates the removal. Lamp dates the return
at inventory, at least a millisecond past any deletion the ledger knows,
because deletion wins a tie. On the first listing only a removal on this
device proves a return, since another device's deletion may describe the
very copy we just found.

## Consequences

The evidence of a removal before inventory stays local. Ordinary first
sight and a completed download leave the portable stamp alone. Local
offload grace starts when the source arrives, even on a slow clock. A
second removal covers the attachment in both the portable ledger and the
manifest queue. If there is no later representable millisecond, the stamp
stays as it was and the inventory still completes.

Dating at placement would lose the protection of the later gather against
a deletion already in the manifest. The portable stamp belongs to the path.
Restoring a backup can still put older bytes back when their file date is
later. After an interrupted import a download can look like a return and
undo a concurrent deletion once. An in-place replacement between inventories
can inherit an old stamp and lose to a deletion.

A restored source cancels only a removal already queued when gathering
began. The writer might have removed the source again while the pass was
reading it.

The engine's check precedes the hand-off to the workspace owner. Before
a manifest removal the owner checks the live digest against the gather.
A readable ledger must still list the source with the same portable and
local arrival stamps. An import can list a fresh attachment of identical
bytes before the owner acts. An unreadable ledger stays
untouched and the digest check still applies. Confirmed absence settles
the act. An unreadable or changed source waits for another pass and keeps
its record even when the server copy goes. On volumes without trustworthy
file identity the owner checks the bytes again. On every volume it checks
the route and identity immediately before a nonrecursive unlink. Another
process can still change the path between that check and the unlink.

These checks cover manifest removal only. Intake can still overwrite a
source attached mid-pass, and the portable ledger still applies during
import. A removal on a slow clock can lose to a later recorded manifest
write. A surviving server file under a tombstone older than the 14-day
retry window can block a new upload until expiry. An older Mac can skip a
source whose file date still predates the deletion until it receives the
later portable stamp.

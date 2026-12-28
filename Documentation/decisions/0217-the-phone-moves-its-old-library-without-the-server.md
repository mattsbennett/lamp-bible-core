# 0217. The phone moves its old library without the server

The phone's old library had to be moved into core's before the first sync, and
the move asked the server first: for its settings bundle, for a listing, and for
its copy of each module that the phone might not rebuild exactly. A server that
never came back, or a bundle that was gone, could then pause a phone for good.
Now every kind moves at launch from the phone's own rows, whatever the server
does. The app waits for it once, on a screen that says what is moving.

What can't move goes to Set Aside in Files. If the move stops, the person can try
again or, by their own tap, open Lamp without those things. They then go to Set
Aside whole.

## Considered options

- **Ask the server first.** We did this, and dropped it because of those pauses.
  A time limit doesn't mend it: running out of time says nothing about whether a
  rebuild is safe to send.
- **Save a copy of every rebuilt module before sync starts.** That keeps a second
  copy of most of the library for good, for the few that a server's copy ever
  replaces.
- **Hand over the old store's record for every file.** A record of a file that
  didn't move whole vouches for bytes the phone no longer has. The phone's copy
  could go up over a newer one, or a missing one be taken for deleted.
- **Ask each module for its pictures, and mend each read that can miss one.**
  Three review rounds each found another. Going through the old folders asks what
  is there instead.
- **Hold sync for the whole library over one module.** One bad file would stop
  everything else.

## Consequences

**A rebuild can stay.** It can lack something the server's file has. A module
that moved whole keeps its records, with the digest of the new bytes, so the
rebuild isn't sent up over the server's. It also means that the server's file
comes down only once its revision differs from the one the phone had. The same
revision leaves the rebuild in use. At a server that no longer has the module,
or never did, the rebuild can go up. A deletion there can take the rebuild if
the two had shared the module.

**A record stands only for a file that moved whole.** The record of any other
module file of that kind is blanked at every server. It still says that the path
was known there, and nothing more. A removal waiting for a module that the old
store still has isn't handed over.

**A rebuilt file isn't lost to a sync.** While a pass runs, a checked copy is held
of each rebuilt or already present module that this server hasn't settled. If the
pass replaced or removed the module, the copy goes to Set Aside and Settings lists
it. If no copy can be made, sync leaves that module alone and does the rest. This
costs a copy and two reads for each, usually in one pass at each server. It ends
once the phone and that server name the same revision, and a later replacement
from there is an ordinary update. A file too damaged to be listed isn't covered.

Any other module is copied before a deletion takes it, if the phone had shared
it with that server but has no revision for it. If that copy fails, the whole
sync stops and tries less often.

**An empty server can still make sync wait.** A provider that is filling its local
folder looks like a new library. So where the phone has records and finds no
bundle, a pass writes nothing, until one pass over the new library has written or
confirmed the bundle there. Only sync waits.

**Only a definite answer sets something aside by itself.** That is a check or a
finished comparison which would say the same each time. Any other error waits for
the person, because it says nothing about the thing it stopped at. A writing whose
form changed, such as footnotes that became plain text, still moves. Settings
names it, and the original is in Set Aside.

**Every old picture is accounted for before sync starts.** It is in the library
byte for byte or in Set Aside, except notes' and writing's pictures that a wipe
had left. A folder that can't be read puts that step off.

**Some things still hold.** A module can be picked by hand during a sync, and
core decides whether that comes after a deletion. One picked just as a deletion
is being read can still go, if the other device's clock is ahead. The last step,
which starts sync, moves only what the phone has and needs no server. Each
waiting removal goes only to the server it was for, at the time it was made
there (0212). It carries the revision the phone had only if the path is the
same, because core may date a removal past a write only of that same copy. A
document or its marks with neither a revision nor a record there is skipped, or
another device's would go.

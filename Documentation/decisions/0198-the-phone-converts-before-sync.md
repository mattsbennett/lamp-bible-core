# 0198. The phone converts before sync

The phone can rebuild a readable module from its old rows and still lose
columns another device needs. Conversion moves every kind before the first
sync and leaves changes to core’s first pass. When a gap in the server’s
history could make core publish a poorer copy, the phone saves the module
in Files and leaves it out of the library.

## Considered options

- Waiting for a settled pass of the phone’s own engine keeps two sync
  engines in use. A missing file can block the move indefinitely, and a
  timeout tells us nothing about whether a rebuild is safe to send.
- Pausing a kind over one module that can’t move holds up sync for the
  whole library.
- Leaving out every module until a download takes it away from the reader.
  Inventing a revision to force that download loses the evidence of which
  copy the phone held. A separate request to fetch it again would have
  to survive an interrupted install.
- Moving every queued deletion at once risks deleting a different file
  at the same path on another server. Core has one removal queue for the
  library. The phone hands over each source’s deletions when it uses that
  source.

## Consequences

Conversion checks the settings bundle before moving a phone that uses
sync. An earlier library needs migration. File records at this source make
the phone wait for a missing bundle. A folder still arriving can look
empty. If the server can’t be reached, only highlights, notes and writing
move. With sync off, the phone can rebuild every kind at launch without
asking the server.

For the six read-only kinds, the phone compares a listed file’s revision
with the one at that exact path and source. A pending write takes
precedence. If the provider cannot supply a revision, the kind waits.
The phone fetches a match unless a tombstone covers that copy. Otherwise,
or if the download is damaged or refused, it rebuilds.

When the listing lacks the file, the phone leaves the module out in two
cases.

- The phone has a revision but the manifest has no entry for the path.
- The manifest names a member but the phone has no revision.

It saves a rebuilt copy in Files, under Set Aside/Not moved, and moves the
rest of the kind. A module that can’t be rebuilt goes there as its rows and
pictures. Core’s pass [leaves the server’s copy
alone](0199-a-device-can-leave-a-module-on-the-server.md) until it changes
or the reader imports the module.

Otherwise the phone rebuilds. A new path can go up. A missing member with a
recorded revision stays readable here. Absence alone never authorizes
deletion.

Before claiming the kind, the phone saves a separate copy in Set Aside
if it has no revision and the server can replace or delete the rebuild.
It gives the archive no pick date. It updates the local digest in existing
records across sources and keeps their revisions. A rebuild can therefore
stay in use until the server revision changes. A file removed between
listing and the first pass can still expose a rebuild to upload.

On each sync pass the phone also checks the opening manifest before
applying deletions. For an installed module archive under a tombstone, if
the phone has no revision at that exact path and source, it verifies a
separate copy in Set Aside. A pending write counts as a revision. This
covers conversion with sync off and a first deletion at a different
source. The phone reuses verified bytes and leaves an occupied name alone.
If it cannot verify a copy, sync pauses for the whole library, Settings
explains why and automatic attempts back off.

Hand picks of read-only modules can proceed during sync. Core decides
whether a later pick supersedes a deletion. A module picked by hand in the
instant between the copy and core’s read can still be deleted if the other
device’s clock is ahead.

This pass check covers deletion only. At a second server holding a
different version of a module, the server version can replace the local
one without a copy in Set Aside. Deletion of a matching highlight set, or
of writing or document review marks without an agreement, makes no copy
either. The copies made during conversion cannot protect later edits.

Read-only notes and writing modules move only as a verified server copy
that matches the rows. If the server has a different version, the phone
leaves its own out and the first pass brings the server’s down. If neither
the listing nor the manifest has the file, or the server’s copy is damaged
or doesn’t match, the phone also saves the rows in Files. It saves them too
if the listing lacks a file the manifest still names, and doesn’t hold that
path back, so the module arrives if its file returns. Personal exports keep their old upload digests so
an unsent edit still reaches sync. A change in storage alone can cost an
extra upload.

A paused kind stays readable in the old store. Other kinds can move,
but sync waits for all nine. The phone can then claim sync under the
same gate, or at the next launch. This tenth claim moves only what the
phone already has, so it needs no server. Each attempt replaces the
removal queue from the active source, or empties it with sync off or at
launch. The first pass at any other source, or at the active one after a
claim at launch, merges that source’s frozen deletions, keeping the later
time. The phone skips modules it holds again and those it left out. Core
decides what happens to a document made again. Once the old store has gone
there are none left to merge: a module deleted before the move comes back
once from a server the phone hadn’t returned to.

The old store drops the file record when it queues a deletion. The move
keeps any newer record. Otherwise it restores the queued revision only
if the path is unchanged. Even an empty record matters for a notes or
writing module. Without one core treats the removal as local to this
device. Only a matching revision can date that removal past a write of
the same copy.

The phone hands a removal over without a server's name. Core names every
server whose file records hold the path (0212), and the move leaves the
active source a record of each. So a removal waits through a change of
provider for the servers that had the file, and goes to no other.

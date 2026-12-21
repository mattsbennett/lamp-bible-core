# 0198. The phone converts before sync

The phone can rebuild a readable module from its old rows and still lose
columns another device needs. The final conversion moves each kind before
sync and leaves changes to core’s first pass. It pauses when a gap in
the server’s history could make core publish a poorer copy.

## Considered options

- The current approach waits for a settled phone pass. That keeps two
  sync engines in use. A missing file can block the move indefinitely,
  and a timeout tells us nothing about whether a rebuild is safe to send.
- Leaving a module out until a download takes it away from the reader.
  Inventing a revision to force that download loses the evidence of which
  copy the phone held. A separate request to fetch it again would have
  to survive an interrupted install.
- Moving every queued deletion at once risks deleting a different file
  at the same path on another server. Core has one removal queue for the
  library. The phone hands over each source’s deletions when it uses that
  source.

## Consequences

Final conversion is switched off. When enabled, it checks the settings
bundle before moving a phone that uses sync. An earlier library needs
migration. File records at this source make the phone wait for a missing
bundle. A folder still arriving can look empty. With sync off, the phone
can rebuild at launch without asking the server.

For the six read-only kinds, the phone compares a listed file’s revision
with the one at that exact path and source. A pending write takes
precedence. If the provider cannot supply a revision, the kind waits.
The phone fetches a match unless a tombstone covers that copy. Otherwise
it rebuilds.

When the listing lacks the file, the phone waits in two cases.

- The phone has a revision but the manifest has no entry for the path.
- The manifest names a member but the phone has no revision.

Otherwise it rebuilds. A new path can go up. A missing member with a
recorded revision stays readable here. Absence alone never authorizes
deletion.

Before claiming the kind, the phone saves a separate copy in Set Aside
if it has no revision and the server can replace or delete the rebuild.
It gives the archive no pick date. It updates the local digest in existing
records across sources and keeps their revisions. A rebuild can therefore
stay in use until the server revision changes. A file removed between
listing and the first pass can still expose a rebuild to upload.

Read-only notes and writing modules need a verified server copy that
matches the rows. Personal exports keep their old upload digests so an
unsent edit still reaches sync. A change in storage alone can cost an
extra upload.

A blocked kind stays readable in the old store. Other kinds can move,
but sync waits for all nine. The phone can then claim sync under the
same gate. Each attempt replaces the removal queue from the active
source, or empties it with sync off. At another source the first pass
merges that source’s frozen deletions, keeping the later time. The phone
skips modules it holds again. Core decides what happens to a document
made again.

The old store drops the file record when it queues a deletion. The move
keeps any newer record. Otherwise it restores the queued revision only
if the path is unchanged. Even an empty record matters for a notes or
writing module. Without one core treats the removal as local to this
device. Only a matching revision can date that removal past a write of
the same copy.

Once handed over, a removal has no source label. Switching providers
before core settles it can take it to the wrong server.

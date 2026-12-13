# 0175. The phone fetches a module for the library, rebuilds only what the server never had, and otherwise waits

The phone kept the rows it needed from a read-only module in
`usermodules.db`. The library needs a file. Rebuilding one from those rows
can give the reader the same answers while losing columns the server's
copy still holds. Sync could then send that poorer copy back as an edit.

With sync on, the phone converts only after a settled pass. It uses that
pass's listing and manifest and the phone's record for the path at the
active source. A record at another source says nothing about this one.

| What the pass found | Record at the active source | What the phone does |
|---|---|---|
| The file is listed at the recorded revision | Present | Fetch it and check its identity and revision. |
| The file is listed at another revision | Present | Wait for sync to settle the change. |
| The file is listed or the manifest names it as a member | Absent | Block the kind (`listedWithoutRecord`). |
| The manifest tombstones the path | Absent | Block the kind and name the module (`tombstoned`, owner rule B). |
| Neither listing nor manifest names the path | Absent | Rebuild. The next pass uploads it once (owner rule A). |
| The file is missing from the listing | Present | Name the missing module and wait (`missingOnServer`). |
| The pass did not settle | Either | Run no conversion. |
| Sync is off at launch | Any | Rebuild from the phone's rows. |

Conversion never deletes a module. A missing file leaves the phone's copy
in place. A tombstone also rules out bringing the file back by uploading
it without the owner's choice. If a required fetch fails, the phone waits
however long it takes. Only switching sync off lets the phone rebuild
a module for which it has a record at the active source.

The phone stages and checks every file of a kind before it makes one
claim for the whole kind. In one transaction in `usermodules.db` it updates
the local digests in existing records for those paths across all sources,
keeps their server revisions, and writes the claim. If interrupted before
commit, readers and sync still use the old rows. After commit both use the
library. The old rows stay in place.

## Considered options

- **Rebuild after three failed passes spanning a day.** A day tells us
  nothing about whether the server holds a better copy. The phone can
  keep reading the old rows throughout an outage.
- **Mark a rebuilt file for a later fetch.** Three review rounds found
  three ways this went wrong. An interruption between replacing the file
  and recording it could send it back as an edit. A failure recovering
  the marker stopped personal sync. Deferring recovery could let the
  stripped copy upload, while a marker we could never resolve cost work
  on every pass. Waiting before the claim removes the need for recovery.
- **Record a made-up revision to force a fetch.** The revision says which
  server file the phone installed. Inventing one makes an unchanged file
  look changed and loses the evidence sync needs to distinguish a real
  server change from a request to fetch again.

## Consequences

A rebuilt copy stays until its file changes on a server. Turning sync back
on against the same server does not by itself fetch a fuller copy. The
same limit applies when switching to another source whose record kept
its revision. Updating the local digest keeps conversion itself from
looking like an edit there.

One missing or unfetchable module can keep its whole kind on the old
store indefinitely. The other kinds and personal sync can proceed.
Before retiring the old store, stage 7 must decide how to handle a kind
that never converts without losing the phone's only copy.

# 0167. A deleted set's path that another set publishes is not deleted

A highlight set's deletion stays in the ledger for good, and on every pass
the library asks it again of the module file the set was published under
(`LampSyncHighlightModules.queuedDeletions`), at the ledger's time. The
mapping from a set to its module ID outlives the set, and the phone names a
new set on a translation `<translation>-highlights` again once the old
module is gone. So the old set's deletion, asked of the reused path, would
tombstone and reap the new set's file.

Now a deleted set's deletion isn't queued for a path another set that
exists here publishes. The mapping is read through the sets that exist
(`setIDsByModule`), as acting on a path already is.

## Considered options

- **Time alone** (before). The loss above.
- **Also hold the deletion back while the server lists a copy at the path
  this device never had**, so a set published there before this device
  deleted, unseen by it, survives. Built, and found in review to open other
  holes: the plan then took the server's file as a member, and an older copy
  of the deleted set it adopted outlived the deletion for good, while a
  pending upload on the folder provider, or a WebDAV GET without an ETag,
  kept the deletion waiting for ever. It goes back to the plan.
- **Skip only a path another set here publishes** (chosen).

## Consequences

- A set published at the reused path by another device before this one
  deleted the old set, and not yet seen here, can still be taken by the
  deletion. That is rarer: it needs the old set deleted here while another
  device makes a new one on the same translation, before a pass between.

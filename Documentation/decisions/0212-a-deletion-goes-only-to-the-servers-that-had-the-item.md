# 0212. A deletion goes only to the servers that had the item

Two libraries that never met can hold different items under one ID, since a
note is named by its verse. A device that joined its whole deletion ledger into
every server it visited deleted the other library's notes with its own. So the
library lists the servers it has met, in order, and keeps beside a deletion
which of them had this device's copy. A pass turns its ledger to its server
before anything reads it: this device's own deletions that aren't that server's
are set aside, and come back where they belong. A deletion heard from a server
that never had this device's copy leaves alone an item that was here before the
device reached that server. So the first turn to a server writes down what is
held, before anything of the server's can be, and coming back from another
server with this one still not met adds to it. All of this is one device's own and never syncs. The ledger's format and what a device with
one server sends are unchanged, so older builds need no change.

Where the record can't say, an item comes back once rather than a deletion
going where it doesn't belong: a note deleted before the first pass at a server
returns from it, and can be deleted again. In the same way an item held before a
server was met is kept from that server's deletion once.

## Considered options

- **Filter the ledger wherever it is used.** About ten places read it, and one
  forgotten sends a deletion to the wrong library.
- **Keep a time per server for each deletion.** Clocks differ between devices,
  and a deletion made during a pass has no order against it. The order in which
  servers were met needs no clock.
- **Keep a whole ledger per server.** Every deletion would be written once for
  each, and one made here would still need a rule for which to write.
- **Keep everything a server deletes until it is met.** A new device whose first
  pass was cut off then brought back what the others deleted meanwhile, on all
  of them, and at every pass while a file of its own stayed refused.
- **Write down which files, not items, came from a server.** From the first file
  taken in, a deletion there of the server's own note on a verse would take this
  device's different note on it.
- **Forget what was only heard on leaving a server.** The next visit would hear
  it again as news and delete another library's item picked up meanwhile. It is
  kept aside as that server's instead.

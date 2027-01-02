# 0224. A file's other copies are taken in as downloads

When two devices write a file at once, iCloud keeps one at its path and the other
as a version of it, or in a new folder renames one to sit beside it. Left alone,
that file never syncs again. For notes, writing and the editable modules of either,
`LampSyncBundlePass` takes in each other copy as the download it would have been,
the copy at the path last, and then asks the library, by value, what that copy
lacks. Only then does it write, and a device with nothing to add writes nothing.

Resolving a version throws it away. So it happens last, once the bundle names the
file that replaced it, and only where every copy went in whole. A copy with a row
or a column this Lamp can't keep stops the settle and leaves every copy, with the
file named as a failure. That file then doesn't sync, which loses nothing. The
check before the import can't prove that reading loses nothing, so each version's
bytes are also kept on the device for 30 days, within 200 MB in all, before it is
resolved. The cost is that a deleted note's text can stay there that long.

The bundle can name a copy that is nowhere, where a pass wrote over it and stopped
before the bundle. Only a device that sent that copy, wrote over it, or took it in
to settle the file, may name the result in its place. To any other it may still be
on its way. If no such device ever syncs again, one with nothing to send waits for
good.

A file beside the path is a copy only if its bytes are the ones the bundle names
for the path, never because of its name. It is read and never removed.

Highlight sets, review marks, decks, and a workspace's documents and files aren't
settled. Their merges either can't say that everything went in, or keep the loser
beside the winner and would keep one for every copy. They stop at a version, as
read-only modules do.

## Considered options

- **Merging and sending again each time**, as a pass does where both sides changed
  a file. Rejected: two devices that settle at once would each leave the other a
  new version, for ever. Writing wherever the bytes differ has the same end with
  three devices, and a test with two doesn't show it.
- **Resolving in the same step as the write.** Rejected: a pass stopped there
  leaves the bundle naming a version that is nowhere, with nothing left to settle.
- **Removing the renamed file once it is taken in.** Left out: another device may
  not have read it, and a wrong removal can't be taken back.

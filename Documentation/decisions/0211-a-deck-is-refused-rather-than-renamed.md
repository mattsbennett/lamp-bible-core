# 0211. A deck is refused rather than renamed when its file is taken

A deck is the ID written inside its file, and the file's name is made from
that ID: anything but a letter, a digit, `-` or `_` becomes `_`, and the rest
after 96 characters goes. So `a/b` and `a_b` are given one file. Lamp used to
save, download, restore and delete by that name, and one deck could replace
or take the other.

Now a file is a deck's own only when it states that ID under the name that
ID is given, and Lamp changes, sends or removes no file as a deck's until it
has read that it is. Where the name is taken, the save, the download or the
restore is refused, the deck already there stays as it was, and the person is
told which two decks they are. A sync says so on every pass until one of them
gets another ID.

`a/b` in `a_b.lampdeck` is still its own file. No deck is moved. So is
`talk` in `Talk.lampdeck` on a disk that opens one file by either name, since
a save over a file keeps the name it had. The IDs `talk` and `Talk` are still
two decks, and only one of them can be kept there.

On such a disk one path on the server stands for the deck. Where the server
holds it under the other spelling, by the ID in its copy, the deck is synced
at that path and its file takes that name. Planned apart, the server's older
copy would come down over newer words.

## Considered options

**Names that can't collide**, by escaping or a digest, would need every
existing deck with such an ID renamed here, on the server and in the phone's
mirror. An older Lamp would go on making the old names, and one deck would be
two files.

**Saving the second deck under a new ID** loses nothing at once, but the
person may never see that it was renamed, and the deck's next import from the
same agent would make another.

## Consequences

- The refused deck stays only where it was until the person gives it another
  ID.
- A save may replace a file that states no ID, since the deck is in hand and
  the file can't be read. A deletion leaves it.
- Such a file is never sent. A good copy on the server takes its place, and
  the damaged file is kept beside it with `.damaged` after its name, since the
  server's copy may be the older. A file that can't be read at all is left.
- A path deleted on another device names no deck, so it takes a file here
  only when the deck ledger names the deck inside.
- A deletion made here is sent for a path only when the server's copy there is
  the one this device last had, or states the deleted deck's ID, or states no ID
  at the deck's own path. That can cost one download. The copy this device last
  had is left where the library names it and it is known to be another deck's:
  its ID is kept with this device's record of it, so nothing is read. A damaged
  file here that was saved after the deletion holds it off.
- Of two decks given one file name, a deletion of one can still take the other's
  file from the server: where a read answers with an older copy than the one
  listed, where another device replaces the file as the deletion is sent, or
  where the file was sent and the library never came to name it. And a deletion
  can be left undone where a server gives a file without its revision and later
  goes back to the copy before it.
- A deck the server has under both spellings isn't synced, and the person is
  told. Either copy can hold words the other lacks. Exporting the newest
  version, deleting the deck, syncing and importing it again leaves one, and
  deletes what the other devices had.
- A deck saved here while the server's copy comes down is kept for that pass,
  and the next one weighs the two.
- Where a deck changed here and on the server, or no record says which did, the
  later save wins and the other version is kept beside it as
  `<name>.lampdeck.kept`, then `.kept-2`. The server's version counts as
  saved when it was sent, so it can win over one saved here after it.
  Lamp never syncs, lists or removes a kept version, so each conflict adds at
  most one, none twice, and at a thousand for one deck the next conflict waits
  until some are moved.
- Slide Studio's save, and a deck opened from a file, keep in the same way a
  version they weren't made from. Where it can't be kept, the save is refused
  and the work held as a draft. Notes that follow a writing
  give way to the newer version instead, and are worked out again.
- A file renamed or copied by hand is left alone and not synced. Deleting its
  deck says which file it is in.
- The phone's mirror of the server's decks still writes by name.

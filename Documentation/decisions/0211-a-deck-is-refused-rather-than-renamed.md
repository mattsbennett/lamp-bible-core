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

`a/b` in `a_b.lampdeck` is still its own file. No deck is moved.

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
  the file can't be read. A download and a deletion leave it.
- A path deleted on another device names no deck, so it takes a file here
  only when the deck ledger names the deck inside.
- A file renamed or copied by hand is left alone and not synced.

# 0210. A writing with a bad picture link waits on its device, and the server's row for it is repeated

One writing linking to a picture that isn't there stopped every writing from
syncing, and some links stopped the whole library. The words are sound, so
they should go out as written. But a device on an older version stops its
whole sync at the second pass after taking in such a row, and a tester's
phone can stay on an old version for weeks.

So it is done in two steps. Every device now takes such a row in, merges it
and passes it on as it came. A device whose own words have such a link keeps
that writing back and sends the rest. The file it sends carries the server's
own row for that writing, unchanged, or no row if the server never had one.
Once every device accepts these rows, `publishesWritingsAsWritten` is turned
on and the words go out as they are.

## Considered options

- **Publish the words now.** Right in the end, but one row would stop every
  older device.
- **Leave the writing out of the file.** An absent row isn't a deletion, but
  a device joining the library would never get the writing, and each device
  that has it would offer it back.
- **Drop the bad link or the list entry.** That changes someone's words, and
  a device merely missing a file would take the picture off everyone's list.

## Consequences

- Words can wait for weeks while every other device shows an earlier version,
  or none. So a device keeps its own record of which are waiting, until the
  server is known to have them, and nothing done elsewhere takes them. A later
  save there is set aside for the person to choose. After a deletion there the
  writing stays on this device alone until it is mended or saved again. Its
  pictures, documents, marks and presentations stay out of sync with it, but
  its sources and chats still sync. A deletion made here is final.
- Which words wait is one record for every server, and it ends when any of them
  has the words. So a deletion they outlived is remembered as its server's, and
  the writing goes back there too. Another server can hold one this device
  hasn't heard of, made by someone who never saw the words. So with more than one
  server listed, they count as saved again when the first has them. Two
  deletions can still take them everywhere: one made at another server after the
  words first went out and before they got there, and one dated by a clock that
  is ahead.
- Only words that can't go out are treated so, even if no pass has met them
  yet. An edit that simply hasn't been sent gives way to a later save or
  deletion, as over any writing. Words here can't have been seen elsewhere
  where the two deletion ledgers name different last saves of the writing.
  That is recorded before the ledgers are joined, since a pass that stops
  after joining them leaves nothing to tell it by.
- The file sent can be the server's to the byte because it repeats a row
  another device has just saved. That alone is no agreement: the server's
  copy is merged first, so the other device's version is set aside and not
  written over by the next save here.
- The server's row has to be read to be repeated. An answer that is neither
  the revision nor the bytes last agreed holds the upload back, or an out of
  date copy could undo a newer row. The pass then asks for another.
- Agreement leaves waiting words out, so if their module is deleted elsewhere
  they are rescued.
- The person is told the writing's title, the link or file, and what mends
  it. It goes out by itself then. A row that goes back as it came is
  listed apart: the server has its words, so nothing is waiting.
- A picture link with a title is held back as well, even to the writing's own
  picture: older devices read the title as part of the filename.
- A module or backup a person exports holds the words as written. Imported on
  a device with an older version, it gives that device a writing which stops
  its sync.
- An example link inside a code block is held back too, since older devices
  read it as a link.
- A list of pictures that can't be read still waits after the second step:
  nothing can be added to it.
- The phone's move to the library keeps the strict check.

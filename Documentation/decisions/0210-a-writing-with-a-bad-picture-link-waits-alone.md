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

- The row left on the server is always from an earlier second than the words
  waiting here, so it can't replace them. A save made elsewhere later still
  does, as over any writing.
- The server's row has to be read to be repeated. An answer from another
  revision than the one the upload replaces holds the upload back, or an out
  of date copy could undo a newer row.
- Agreement leaves waiting words out, so if their module is deleted elsewhere
  they are rescued.
- The person is told the writing's title and what is wrong. It goes out by
  itself once that is mended.
- An example link inside a code block is held back too, since older devices
  read it as a link.
- A list of pictures that can't be read still waits after the second step:
  nothing can be added to it.
- The phone's move to the library keeps the strict check.

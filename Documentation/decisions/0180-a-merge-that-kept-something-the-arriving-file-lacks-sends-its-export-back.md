# 0180. A merge that kept something the arriving file lacks sends its export back

A download was recorded as agreed whenever nothing had changed here since
the gather, though the merge could keep a row the file lacked. Presence
travelled and content didn't, so a restored item stayed on one device for
good. A library now records its own export as agreed only when the file
answers for every row it holds, and sends a stable merge that kept a
missing row, a later local copy or a winning module record back in the same pass.

## Considered options

- Counting a moved presence as a local change adds a date test and misses
  a collection emptied elsewhere.
- Recording the downloaded digest and waiting for the next pass can leave
  the item stranded because the Mac starts no pass for it.

## Consequences

- A copy set aside as a conflict waits for the reader.
- A key the file carries counts as answered even if the importer refuses
  the row. Keeping a later local copy still triggers an upload.
- The upload requires the revision just downloaded. With no revision or
  a refused write, the downloaded digest leaves the change for the next pass.
- A file read between another device's upload and its bundle update is
  merged under the older ledger. A row skipped then is not read again
  until the file changes.

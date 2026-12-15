# 0180. A merge that kept something the arriving file lacks sends its export back

A download was recorded as agreed whenever nothing had changed here since
the gather, though the merge could keep a row the file lacked. Presence
travelled and content didn't, so a restored item stayed on one device for
good. A stable merge now sends a missing or later row back in the same
pass, once per save, so two devices that each refuse a different row
cannot keep sending their copies back and forth.

Each source's file record keeps the latest mark offered for each key,
even when later files omit other rows. The key is a digest of the row
identity. For notes and writings the mark covers the stored second and
ledger presence, so restoring the same bytes again earns another send.
Highlights use presence, themes also include their name and description,
and a newer set uses its own second. A winning module record always goes
back up because both devices take the same winner.

## Considered options

- Counting a moved presence as a local change adds a date test and misses
  a collection emptied elsewhere.
- Recording the downloaded digest and waiting for the next pass can leave
  the item stranded because the Mac starts no pass for it.
- Remembering only the last set of offers lets three devices alternate
  which rows are missing. Remembering offers in the library can suppress
  a send if the pass stops before it saves its file records.

## Consequences

- A copy set aside as a conflict waits for the reader.
- A key the file carries counts as answered even if the importer refuses
  the row. A later local copy still earns an offer.
- The upload requires the revision just downloaded. With no revision or
  a refused write, the downloaded digest leaves the change for the next pass.
- A device that refuses a row keeps its own copy. Each save costs the
  holder one offer that cannot land there.
- If a peer drops the same row again without a deletion, the holder
  records its own export as agreed and waits for a change here to resend.
  This can happen even when no device refuses the row. A offers a row
  it has picked again. B reads A's file before A updates the bundle,
  skips the row under the older ledger and uploads its own edit without
  the row. A downloads B's file, remembers the mark it offered and does
  not send the row again. If C missed the offer too, B and C get the
  row only when A next changes the file.
- Above 32 rows in one scope a single digest covers the whole set.
  Alternating omissions can then trigger repeat sends on three devices.
- Forgetting the path forgets its offers. A new source starts with none.

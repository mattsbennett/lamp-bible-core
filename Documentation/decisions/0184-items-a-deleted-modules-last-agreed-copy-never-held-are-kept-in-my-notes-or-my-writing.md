# 0184. Items a deleted module's last agreed copy never held are kept in My Notes or My Writing

Deleting a module on one device used to take with it notes written offline
on another, even when no ledger entry named them. This narrows
[0182](0182-a-notes-or-writing-module-is-edited-as-rows-beside-the-collections-unless-its-file-says-it-is-read-only.md)'s
“what the ledger leaves goes with the file” rule. When the module goes,
the device carrying out the deletion rescues each remaining item the last
agreed copy does not hold as it is now.

## Considered options

- Keeping a writing's ID, as we did for an open editor. A presence under
  that ID can make a third device's copy of the module later than the
  tombstone and bring the module back.
- Comparing a save with the manifest write. The clocks may differ and a
  save during a pass can look agreed when it never went up.
- Keeping the module alive with those items. A deletion could then fail
  whenever another device was offline.

## Consequences

- If the gathered export matches the digest recorded for that path at
  any source, only items with pending conflicts need rescue. This also
  covers modules synced before the pass began keeping item lists.
- Otherwise the pass compares item keys and save seconds with the last
  agreed list. A missing list rescues every remaining item. A pending
  conflict overrides even a matching key and second. An empty writing
  has nothing to rescue.
- An item the server held as it is now still goes with the module, even
  if the deleting device had never taken it in. The owner deferred rescuing
  those items until both phones delete item by item.
- A personal note goes to My Notes on its verse, under a divider if a
  note is already there. A writing goes to My Writing under a fresh UUID
  with its text and pictures. Documents, review marks, sources and chats
  stay under the old ID. The old media folder is swept after commit
  unless still shared. Even if the server holds a picture under the old
  ID, it cannot supply it under the new one. If the device cannot place
  a picture, it drops the metadata entry, replaces the link with its alt
  text or `[Picture unavailable]` and reports the loss in the notice.
- Only the new home records a save. The same write removes the module
  and leaves a notice with the new writing IDs or note verses. It tells
  the reader where the work went, whether any workspace files stayed
  behind, whether a note was appended and whether any pictures could not
  be kept. Acknowledging a notice or erasing its kind clears it.
- An open editor saving a draft after its module disappears uses the
  same destinations and fresh writing ID, tells the reader directly and
  leaves no pending notice. An empty draft saves nothing.

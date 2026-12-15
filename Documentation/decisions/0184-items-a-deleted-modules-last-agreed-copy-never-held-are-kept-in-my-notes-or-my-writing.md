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

- Agreement at any source counts. The pass keeps item keys and save
  seconds with the agreed export. A missing or stale list errs towards
  rescue. A pending conflict can need rescue even with identical exports.
- An item the server held as it is now still goes with the module, even
  if the deleting device had never taken it in. The owner deferred rescuing
  those items until both phones delete item by item.
- A personal note goes to My Notes on its verse, under a divider if a
  note is already there. A writing goes to My Writing under a fresh UUID
  with its text and pictures. Documents, review marks, sources and chats
  stay under the old ID.
- Only the new home records a save. The same write removes the module
  and leaves a notice on that device until acknowledged. It tells the
  reader where the work went, what stayed behind, whether a note was
  appended and whether any pictures could not be kept.

# 0184. Items a deleted module's last agreed copy never held are kept in My Notes or My Writing

Deleting a module on one device used to take with it notes written offline
on another, even when no ledger entry named them. This narrows
[0185](0185-making-a-module-editable-skips-items-held-elsewhere.md)'s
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
- Putting old IDs in the notice. An autosave can run before the pass
  returns, and a reader can dismiss the notice while the editor stays open.
- Skipping an open item. Closing the editor without typing would lose
  the unsynced work.
- Leaving a tombstoned path installed. A deletion arriving one pass
  later would still rescue every item after conversion.

## Consequences

- If the gathered export matches the digest recorded for that path at
  any source, only items with pending conflicts need rescue. This also
  covers modules synced before the pass began keeping item lists.
- Otherwise the pass compares item keys and save seconds with the last
  agreed list. A missing list rescues every remaining item. A pending
  conflict overrides even a matching key and second. An empty writing
  has nothing to rescue.
- A fetched copy made editable, or a client's own module moved into the
  library, keeps the items it took as the agreed list when a source
  recorded those bytes at that path and no removal is queued here.
  Untouched, the module then goes whole even when its export differs from
  those bytes. An item edited since is still rescued. A hand pick no
  source recorded keeps no list, and neither does a module edited between
  its last upload and the move, so the device rescues all of that
  module's items.
- An item the server held as it is now still goes with the module, even
  if the deleting device had never taken it in. The owner deferred rescuing
  those items until both phones delete item by item.
- A personal note goes to My Notes on its verse, under a divider if a
  note is already there. A writing goes to My Writing under a fresh UUID
  with its text, pictures, documents and review marks. The rest of its
  workspace is copied there (0208). The old media folder is swept after commit
  unless still shared. Even if the server holds a picture under the old
  ID, it cannot supply it under the new one. If the device cannot place
  a picture, it drops the metadata entry, replaces the link with its alt
  text or `[Picture unavailable]` and reports the loss in the notice.
- A rescue keeps this device's copy of an item with a pending conflict.
  The other device's set-aside copy goes with the module.
- Two devices rescuing text for the same verse each append to the same
  My Notes note. The later save wins. Different saves in the same second
  leave a conflict.
- Only the new home records a save. The same write removes the module
  and leaves a notice with the new writing IDs or note verses. It tells
  the reader where the work went, whether any sources or chats stayed
  behind, whether a note was appended and whether any pictures could not
  be kept. Acknowledging a notice or erasing its kind clears it.
- The removal records where each rescued item went in the same write.
  The link lasts until the same module ID is removed again, the destination
  is gone or the reader erases that kind of data. Dismissing the notice
  leaves the link in place.
- An open editor saves into the rescued copy if the rescued copy's
  save second is unchanged and the editor held the version rescued. The
  iPhone's note editor can't say which version it held, so there the
  unchanged second is enough
  ([0204](0204-an-automatic-note-save-is-checked.md)).
  A personal note replaces what the rescue appended by starting from
  the My Notes text and attachments held before the append. Otherwise
  both are kept. The note follows a divider, or the writing gets a fresh
  ID and takes pictures from the original or the rescued copy. The Mac
  also keeps both when another editor holds the rescued writing. The
  editor tells the reader directly and leaves no pending notice. An
  empty draft saves nothing.
  A recovered note records the same link when no usable link is held, so a
  later recovery for that module and verse replaces its own earlier copy
  while the My Notes note is unchanged. Drafts from two modules on one
  verse, recovered in turn, each append.
- When two note panes on the same module verse recover in turn, the
  later draft replaces the earlier one if it was told of it, or can't say.
  Otherwise both are kept.

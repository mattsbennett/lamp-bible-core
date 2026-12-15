# 0182. A notes or writing module is edited as rows beside the collections, unless its file says it is read-only

The phone has always let readers write in notes and writing modules of
their own, and the Mac held every one read-only. A library now keeps an
editable module as rows beside My Notes and My Writing, either by creating
it there or by making an installed module editable before gathering.
The file's own flag is the test because it is the phone's, so no library
needs translating and no new marker has to reach files already published.

## Considered options

- The published path alone decides, and everything outside the two
  collections is read-only. We did this and dropped it because the phone's
  own modules could never be edited on the Mac.
- A marker for modules made in Lamp. Files already on servers carry none,
  and the phone would need a second rule.
- A list of editable modules in the settings bundle. A second source of
  truth could disagree with the file it describes.
- Keep the module installed and rewrite its file on each edit. Two devices
  editing would replace each other's file whole.
- Fold the module into My Notes or My Writing. This sent entries back to
  the phone a second time under the collection's identity.
- First conversion kept every item for every installed copy. The owner
  narrowed this to dated hand picks on 2026-12-14 because a download
  could otherwise bring back items the reader had deleted.

## Consequences

- A notes or writing source with `meta.isEditable: false` compiles to a
  read-only file. Neither hand import nor adoption converts it. Omitting
  the flag or setting it to `true` allows conversion.
- An arriving file goes by what the library holds under its ID. Held
  editable, it merges item by item whatever the flag says, and the next
  export says editable. Otherwise it installs whole, read-only.
- Conversion is automatic for a client that asks. After the ledgers and
  before each gather the library considers installed files, excluding
  bundled modules. An absent or null `is_editable` or an integer 1 allows
  conversion. A read-only file, two notes on a verse, an item held
  elsewhere, an ID creation would refuse or an unreadable file leaves the
  module installed. The pass says why. A file arriving during a pass waits
  until the next one.
- The first time the library makes an installed module editable, it goes
  by the [copy's date](0181-an-installed-copys-date-is-kept-when-the-copy-is-made-editable.md).
  A dated hand pick keeps every item, even one the deletion ledger marks
  as deleted, and records each present in the same write. That presence
  syncs, so an item can reappear on the device that deleted it. A downloaded
  or restored copy is merged under the ledger and records nothing, so a
  deleted module whose file comes back holds only what survived, sometimes
  nothing. A client's first conversion of its own collections, editable
  modules and highlights is a separate call and still keeps every item.
  Once the library holds the editable record, retries and later syncs
  apply the ledger.
- A writing's ledger entry is keyed by its ID alone. Deleting the My Writing
  copy also names a same-ID writing in an installed module. A dated hand
  pick keeps it when made editable. A downloaded or restored module loses
  it and then publishes the module without it. Deleting the copy in My
  Writing to let a downloaded module become editable therefore deletes
  the writing in the module too.
- After a merge, a library still holding a row the file lacks, or a later
  copy of one, offers its export back in that pass, subject to the
  [once-per-save bound](0180-a-merge-that-kept-something-the-arriving-file-lacks-sends-its-export-back.md).
- Removing the install first would lose a hand-installed file on a crash.
  Instead the record and items commit together before the install goes.
  If cleanup fails, the pass reports that the module is editable and the
  installed copy still awaits removal. Only the rows publish and a retry
  merges again, respecting edits and ledger deletions. Pictures stay put.
- One side editable and the other installed is stable. The installed side
  takes changes whole and sends nothing back. A new install can still
  publish its file to a server that lacks it.
- The first holder of an item ID wins. On a merge the other module's copy
  is skipped and reported, without recording a deletion. On conversion
  even one such skip rolls back the entire import. A writing folded
  earlier stays in My Writing (owner, 2026-12-13). A folded note has its
  own My Notes key and stays beside the module note.
- If one device holds a writing in My Writing and another holds its ID in
  an editable module, real edits can send My Writing back and forth,
  dropping and restoring that entry. The same can happen to a module file
  when a legacy My Notes row holds the module note's key on one device.
  Neither device gives up the copy it holds.
- The later edit of the name, description, author or version wins for the
  whole record. An undated record loses to any timed one. If an older
  writer drops the time, a library holding a later record sends its export
  back next pass. Other libraries meet it there. The same ID made twice
  in the same kind is one module. Creating it under a read-only server
  file's ID can make that file editable on converting clients.
- Deleting a module records each item through the ledger, then queues the
  path after commit, dated past the module record. Only a path with a file
  record on this source carries a removal to the server. While absent
  here, it is re-dated past a manifest write of the recorded revision
  unless the listing shows a different copy. This covers a deletion
  during upload. Without a saved record, or if the queue write fails,
  the server copy can come back.
- Re-creation cancels a queued removal. Each bundle update checks the
  original queue entry again before publishing a tombstone. A creation
  after that check can still race the server write.
- Elsewhere, what the ledger leaves goes with the file unless a surviving
  item was saved or the record edited after the deletion. Then the module
  comes back holding what survived. An edit to that module during the pass
  defers removal. Each module has its own revision and cached export.
  Items removed with the file leave no fresh ledger entry, so documents
  of a writing the deleting device never held can stay on the server.
- Pictures stay on the server. A library without the module stops fetching
  them once its path leaves the manifest. A writing's picture is placed
  in its writing ID's folder even when another module holds that writing
  here. A missing member comes down again on the next pass. A local-only
  picture has no such guarantee, so cleanup keeps folders claimed by
  installed writings, including names the disk treats as the same.
- Installed modules still need an embedded ID matching the filename and
  the columns reading and search need. They share one ID space. An older
  `.LAMP` spelling can replace a held `.lamp`. A local module can hide a
  bundled one of another kind from lookups by ID alone. Twin-spelled
  paths await the byte-exact identity change.

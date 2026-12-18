# 0185. Making a notes or writing module editable skips items held elsewhere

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
- One item held elsewhere left the whole module installed. The owner
  dropped this on 2026-12-15 because one item blocked every other item.
- Edit a personal note in place under the module's key. A save could
  cancel a deletion of the module's note elsewhere. A deletion would
  remove the module's note and leave the other device's My Notes copy
  free to come back under the verse's own key.
- Keep the installed file beside the rows. The library would import it
  again on every pass.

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
  conversion. The library refuses conversion only for a read-only file,
  two notes on one verse, an ID it would refuse on creation or an
  unreadable file. The pass says why. A file arriving during a pass
  waits until the next one.
- The first holder of an item ID wins. Conversion skips an item held
  elsewhere and records the skip in the same write as the rows.
  `itemsHeldElsewhere` lists it until the holder lets it go. The skip
  records no deletion. A writing folded earlier stays in My Writing
  (owner, 2026-12-13). A folded note has its own My Notes key and stays
  beside the module note.
- If the copies differ, conversion drops the module's version here.
  The next upload of the module drops it from the server. A merge
  already does the same.
- The first time the library makes an installed module editable, it goes
  by the [copy's date](0181-an-installed-copys-date-is-kept-when-the-copy-is-made-editable.md).
  A dated hand pick keeps every item it can take, even one the ledger
  marks as deleted, and records each present in the same write. That presence
  syncs, so an item can reappear on the device that deleted it. A downloaded
  or restored copy is merged under the ledger and records no presence, so a
  deleted module whose file comes back holds only what survived, sometimes
  nothing. A client's first conversion of its own collections, editable
  modules and highlights is a separate call and still keeps every item.
  Once the library holds the editable record, retries and later syncs
  apply the ledger.
- Deleting the module leaves the skipped item with its holder. Deleting
  the held copy of a writing deletes it everywhere. A writing's ledger entry
  names its ID alone. Once conversion has skipped it, even a dated hand
  pick has no installed copy left to bring it back.
- A personal note held in My Notes under a module's key releases that
  key on its first save or deletion there. Other devices keep the
  module's note, which can arrive here on the next merge.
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
- Deleting a module records its own rows through the ledger, then queues the
  path after commit, dated past the module record. Only a path with a file
  record on this source carries a removal to the server. While absent
  here, it is re-dated past a manifest write of the recorded revision
  unless the listing shows a different copy. This covers a deletion
  during upload. Without a saved record, or if the queue write fails,
  the server copy can come back.
- Re-creation cancels a queued removal. Each bundle update checks the
  original queue entry again before publishing a tombstone. A creation
  after that check can still race the server write.
- Elsewhere, the module comes back with what survived if a surviving
  item was saved or the record edited after the deletion. An edit during
  the pass defers removal. Otherwise what the ledger leaves goes with
  the file, except for [items the device rescues](0184-items-a-deleted-modules-last-agreed-copy-never-held-are-kept-in-my-notes-or-my-writing.md).
  Each module has its own revision and cached export. Items removed with
  the file leave no fresh ledger entry, so documents of a writing the
  deleting device never held can stay on the server.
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

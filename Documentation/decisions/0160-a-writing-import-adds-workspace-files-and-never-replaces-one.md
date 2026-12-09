# 0160. A writing import adds workspace files and never replaces one

An import's manifest names a writing's documents and sources under that
writing (`"documents"`, `"sources"`), and Lamp adds each to the writing's
workspace only where nothing of that name is there, through
`LampWritingImportWorkspace`, a capability apart from the import's store. A
name already there, with other bytes, is left alone and said; with the same
bytes it is already there, so importing again changes nothing. Undo takes
back only a file whose bytes are still the ones added, and keeps a writing
whose workspace still holds any document or source. The reason: a workspace
holds work Lamp cannot date or merge (an outline the writer has been
editing, a source they annotated), so an import must never be able to cost
the writer an edit. The cost is that a corrected file under the same name
does not come in by importing again; the writer renames or removes theirs.

Lamp adds and takes back documents and sources only on a library whose
disk ignores case in names, as default APFS does and the owner's library
is. On a disk that tells `Research` from `research`, a name, the folders
above it and the spelling undo looks for could each be two files, and four
review rounds found a new way for that to take the wrong one; refusing
there removes the case. The import's row says so, and an undo there keeps
its record.

## Considered options

- **Replacing when the file is newer**: a file's date says when it was last
  saved, not whether it holds the writer's edits; a copy re-exported by an
  agent is always newer than the outline the writer spent the week on.
- **Renaming to "name 2", as the pane's add does**: every import would add
  another copy, which then syncs to the phone as a document of its own, and
  importing again would never be a no-op.
- **Widening `LampWritingImportStore`**: the store is the library's, and the
  phone answers it; a workspace is the Mac's files, and a store method with
  a default for the phone is the shape that once refused every deck.
- **A row per file**: a folder of 500 sources would be 500 rows to tick, and
  a writing whose text is unchanged takes its new files through one row.

## Consequences

- A process of the same user can swap a folder for a link while an import
  reads or an undo takes back: the folder above the one chosen, a folder
  between the walk's look and its listing, or the shared objects folder
  under the path-based pruner. As in 0012, such a process already has the
  user's files and running code, so this is correctness, not security; each
  read stays one O_NOFOLLOW open of a regular file, held to the plan's
  digest.
- A source that grows before an agent's request is staged can be staged in
  a row past its total; Lamp's plan refuses the row again, and the copy at
  Import stops one byte past a file's limit.
- Undo compares data only: Finder tags or a resource fork added to a file
  since are lost when it is taken back.
- Undo never records a source missing from this Mac as deleted everywhere.
  If recording a removal fails after the source was unlinked, the undo is
  kept and says so, and asked again finds the source gone and records
  nothing: a published source then comes back from the server on the next
  pass. It comes back; it is not lost.
- Undo verifies a file's bytes before taking it back, so a file re-attached
  with the same bytes after a partial undo is taken back by a retry too.
- A source whose bytes match a shared object already in the library is
  linked to that object, and its own quarantine mark is not kept, as the
  pane's add does today.
- An object published for a source whose placement then fails stays in the
  shared objects folder; nothing prunes objects no workspace links to.
- The first look at a library's workspaces moves an earlier `Devotionals`
  folder to `Writing` by path, and follows a symlinked `AgentWorkspaces` to
  do it; that needs the person to have made the link.
- A shared object that an ACL lets someone write to stays writable through
  that grant after its permission bits are cleared, as with the pane's add;
  nothing in Lamp sets ACLs on the shared objects folder.
- Undo's check of a source reads to the end of a file that grows while it
  is read; it costs time only, and the digest still guards the unlink.

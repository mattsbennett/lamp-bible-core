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

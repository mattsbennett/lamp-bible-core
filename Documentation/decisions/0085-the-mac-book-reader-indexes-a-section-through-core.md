# 0085. The Mac book reader indexes a section through core, and draws a figure with no parts by its content

Status: Accepted, 2026-11-29. Mac 4b326418, on core 1820e7a. Supersedes the
lines of 0079 named below; 0079 stands otherwise. Held by `BookFigureTests`.

## Context

0079 drew a figure by its parts and never by its stored `content`. Core's
`LampBookSectionIndex` then read a figure as its `content`, so the Mac handed
it a stand-in, each figure as a list of its parts' texts
(`BookFigureParts.sectionIndexBlocks`), until core's index read figures by
their parts. 0079 also left three edge cases on record: a figure book built
before core 8e69210, a phrase only in a table's own legend going unsearched,
and the stand-in itself.

Core 1820e7a reads a figure in the index as the readers draw it: by its parts,
and by its `content` only where no part draws
(`LampBookDrawnText.drawsContentInstead`). It also reads a table's legend in
both projections, so a section's words include its titles.

## Decision

- **The index comes from core.** `BookSectionReaderDocument` calls
  `LampBookSectionIndex(blocks:)` with the decoded blocks, figures and all.
  The stand-in is gone. A footnote cited only in a figure part is still
  listed, one cited only in a stale `content` beside drawn parts is still not,
  and a heading after a figure keeps its block index.
- **A table's legend is searched.** "Search this book" reads core's
  `LampBookSection.content`, which now holds a table's legend titles, so a
  phrase only in that key finds its section. The book's full-text index holds
  it once the book is rebuilt on core since 1820e7a.
- **A figure with no parts that draw is drawn by its content.** Where
  `drawsContentInstead` is true, `BookFigureView` draws the stored `content`
  as a paragraph is drawn (`BookProseView`, with the pictures and recordings
  its `media` annotations name, and no alt text as a caption) in place of its
  parts. Otherwise it draws its parts as before, and never the content beside
  them. Before this change such a figure had no parts and drew nothing. The
  rule is core's, so the index and the reader agree on which texts are drawn,
  listed and styled up front.

This supersedes these lines of 0079:

- "never by their `content`" (Decision, Figures): now "never by their
  `content` while a part draws".
- the stand-in and "That stand-in goes when core's index reads a figure by
  its parts" (Decision, Figures): it has gone.
- in Recorded edge cases, the legend case and part of the pre-8e69210 case,
  as below.

## Edge cases from 0079

- **Index stand-in: closed.** Core's index replaces it.
- **Table legend not searched: closed** for "Search this book", which reads
  section words at load time. A book's full-text index built before 1820e7a
  lacks the titles until it is rebuilt.
- **Figure book built before core 8e69210: partly closed.** A figure stored
  with its words in `content` alone now draws them, and its index lists what
  it cites. A figure with parts and no stored projection still draws words
  that "Search this book" misses: the search reads `.asContent`, by design in
  core, and that is unchanged. As in 0079, no such book is bundled or served.
  The note at `filteredSections` says so.

## Consequences

- One rule for which a figure draws, its parts or its content, is now read by
  core's index and by the Mac reader. The phone follows the same rule except
  where an empty part is involved (core's note on `drawsContentInstead`).
- `BookProseView.media(in:document:)` is the one reading of which media a
  prose text draws, shared by blocks and by a figure drawn as its content.
- A legacy figure whose only child draws nothing, such as an empty list,
  still draws blank, because core's `drawsContentInstead` asks for no
  children rather than no child that draws (Codex's review). Core is joining
  it with its exhaustive `draws`; the Mac follows when that lands.

Rejected:

- Drawing the content beside the parts wherever it exists. A content stored
  beside parts is the compiler's projection of them, or stale, so drawing both
  shows the figure twice or shows words the parts no longer hold (0079's
  reason).
- Drawing the content as a figure part, through `BookFigureParts.parts(of:)`.
  That would put a second decision about what draws on the Mac, next to core's,
  and the differential check against core's `.asParts` walk would no longer
  compare like with like.

# 0108. A commentary's front-matter outline is core's

Status: Accepted, 2026-11-30. Held by `LampCommentaryFrontMatterContentsTests`
and `aPageCarriesItsStoredBlocksAndTheOutlineReadsTheExample`. Follows the
rich-modules plan's step 6 (core's front-matter reads) and asked for by the
Mac before its M3.

## Context

Core reads a book's front-matter sections in order
(`LampCommentaryReader.frontMatterSections`) and one section with its blocks
(`frontMatterSection`). Several rules sit on top of that list:
- which sections are at the top;
- what the reader's entry into the front matter is titled, and which section
  it opens;
- the sections above, below and beside one.

The phone wrote these in `CommentaryFrontMatterContents` for its P3. The Mac's
M3 needs the same rules and would have written them a second time. The Mac
also keys its pane's drawing by a fingerprint of the content. A commentary
unit carries its stored `blocksJSON` for that, but a front-matter page
carried only its decoded `blocks`, which are not `Hashable`.

## Decision

- **`LampCommentaryFrontMatterContents(sections:)`** in LampCore holds the
  rules, lifted from the phone's:
  - `topSections`: under no section, or under one not among these sections
    by its id's bytes, whether the module lacks it or it is filed in another
    book;
  - `entryTitle`: nil with no sections, the only top section's title, or
    "Front Matter" for several;
  - `entrySectionID`: the only top section's id, else nil, which opens as a
    list;
  - `section(_:)` and `ancestors(of:)`, outermost first;
  - `below(_:)`, every nested section in order, and with nil all of them;
  - `neighbours(of:)`, the sections before and after in the reader's order.
- **Ids by bytes.** Every id is compared with `LampExactID`, as SQLite and
  the compiler compare it. Of an id given twice, the first is the one found.
- **A parent chain ends.** It stops at a row it has already passed, and at
  a parent not here. It tracks rows, not ids, so a row under another row of
  its own id is not taken for a loop.
- **The outline follows the reader.** The reader and the link resolver
  both follow a section's `parent_id` as stored, and the outline takes the
  parents the reader gives. A section's `depth` is its stored depth. An app
  indents by `ancestors(of:).count`, which follows the outline.
- **`LampCommentaryFrontMatterPage.blocksJSON`** is the stored column, read
  as a unit's text is read. The two-argument init stays, giving nil, so
  existing callers build unchanged.

## Corrected while lifting

Three of the phone's rules were wrong at an edge:
- **`below` used the first row of an id.** It found each section's parents
  by looking the section up by its id. A second section with an id the
  first already holds was then listed under the first one's parent. Core
  walks each section's own parent chain.
- **Repeated ids looked like a loop.** The walk remembered ids, so under
  `root > dup > dup`, the second `dup` seemed to loop and was left out of
  `below("root")`. Core remembers rows. Codex found it.
- **A parent elsewhere was not a top.** `topSections` took only a section
  with no parent. A parent missing from the list left the section in no
  list, and the entry could open the only other top. Codex found it.

The compiler refuses a repeated id within a book, so only a file it did not
build can show the first two.

## Rejected: joining a parent by its book too

Codex's second round found that a hand-made file can file a section's parent
under another book, and that a section of the same id in the child's own
book then takes it in. Joining the parent by book as well fixed the outline.
But the third round found it split the reader from the link resolver, which
still follows `parent_id` across books, and from the stored depth. The
compiler nests each volume's sections within its own book, so only a file it
did not build can do this. It would show a section under the wrong heading,
with nothing lost and no link opened wrongly. The join was reverted, and
that case is kept as an edge.

## Consequences

- Both apps build the outline from core. The phone can drop its copy of the
  rules and keep its own `place(of:)` and titles.
- The "Front Matter" title is English, as the phone's was. An app that
  localises can test `topSections.count` itself.
- `below` costs the number of sections times their depth, which is fine for
  front matter.
- **A test of the loop guard cannot fail quickly.** With the guard removed,
  `ancestors` loops forever, and `.timeLimit` cannot stop a loop that never
  suspends. The bite check hung, as expected, and its process was stopped
  by hand.

# 0112. The Mac draws a commentary's front matter in the commentary pane

Status: Accepted, 2026-12-01. Mac bac5335e..0e7cf051 on main (on 4f56b0de): bac5335e, b3aaf618, 6b2a45f5,
31969578, d6c7e0cd, 9f0ab0ef, b81b36fa, 3a6b786b, 1bd66a65 and
0e7cf051. Held by `CommentaryFrontMatterTests`,
`CommentaryFrontMatterPaneTests` and `CommentaryFrontMatterSearchTests`.
Follows 0108 (the outline is core's) and 0109 (front matter in the search
merge); M3 of the rich-modules plan for the Mac.

## Context

A 2.3 commentary carries front matter: introductions, outlines and key
themes, as sections nested in a book. Core reads it (`LampLibrary`'s
`commentaryFrontMatterSections`, `commentaryFrontMatterSection` and
`commentaryMedia`), and 0108 gave both apps its outline
(`LampCommentaryFrontMatterContents`) and a page's stored blocks
(`LampCommentaryFrontMatterPage.blocksJSON`). The phone draws it (P3). The
Mac drew none of it.

The commentary pane already draws a 2.3 unit's blocks (M2): one TextKit 2
text view, built off the main thread, prose as text and each table, figure,
picture or recording as one attachment hosting the book reader's view. A
78 KB section of ESVSB's front matter is the size at which 0082 replaced a
SwiftUI stack with that text view.

## Decision

### Item 1: a section is the pane's own document

- **The writer draws blocks for a section as for a unit.** Its
  `blockPieces` and `blockAttachment` take a section id and a module id in
  place of a `LampCommentaryUnit`, which they used for nothing else. M2's
  tests pass unchanged.
- **`CommentaryFrontMatterPlace`** (module, book, optional section id) is in
  `LampBibleMacSupport`. Two places are one only where their ids are the same
  bytes (`LampExactID`), as core reads them. With no section id it is the
  book's front matter from its top.
- **One read, all core's.** `CommentaryFrontMatterReader.load` asks the
  library for the book's sections, then the section (the place's, or the
  only top-level one, `entrySectionID`), then the volume's media. The media
  go into a `CommentaryModuleMedia` with the commentary's library folders,
  as a chapter's do. It answers `.page`, `.top` (several top-level
  sections, no section asked for) or `.missing`. The Mac keeps no copy of
  the outline rules.
- **`CommentaryDocument.build(frontMatter:style:)`** draws:
  - the sections above, as the outline path is drawn, each title a link to
    its section;
  - the title;
  - the blocks, through the same `blockPieces`, with no notes (front matter
    has none);
  - every section below, each a link, set in by
    `ancestors(of:).count` below the one shown.

  `.top` draws "Front Matter" and every section. `.missing` draws no
  document.
- **A section's link is the pane's own attribute** (`CommentarySectionMark`
  under `.lampCommentarySection`), as a note's marker is, so a module's text
  cannot forge one.
- **No anchors, no targets.** No verse is followed to a section and nothing
  in it reports a verse: `target(for:)` and `anchorIndex(containing:)` are
  nil.
- **The key** is the place drawn (`Key.frontMatter`), the title and a
  fingerprint: the outline's sections by bytes, the section's stored
  `blocksJSON`, and its media. A chapter's key leaves `frontMatter` nil, so
  the two never meet in `CommentaryDocumentCache`.
- **Links to places stay words.** A citation opens its preview, as a unit's
  does; a link naming a place is plain words until M4.
- **Fixed in Codex's first round.**
  - The fingerprint hashes the stored `blocksJSON` and the titles by their
    bytes. Swift's hashing took a composed and a decomposed web address
    for one, so a section whose link changed form kept its stale document.
  - A section's link is set in at most six steps (132 points). At depth 16
    the indent took the inspector's whole width at its narrowest (332
    points inside its insets), and the link drew nothing.

### Item 2: the pane shows a place, stands apart, and offers the way back

- **The owner's call (2026-12-01): front matter opens in the commentary
  pane.** `StudyPaneState.commentaryPlace` holds the place, per tab; nil
  follows the reader.
- **What the pane shows is one pure rule** (`CommentaryPaneContent.resolve`):
  - the place, while its commentary is the pane's and is installed, ids by
    bytes, whatever chapter the reader has or none;
  - otherwise the reader's chapter, "No Chapter Selected" or "No Commentary
    Installed".
- **What brings it back is one function, told why**
  (`StudyPaneState.returnToReader(because:)`, round 3 below).
- **One pane for both.** The chapter and the front matter go through the
  same `CommentaryTextPane`, so a change between them is the pane's own
  change of document.
- **Front matter stands apart from the scroll link.** While it shows, the
  coordinator does not follow the reader or a selected verse. It reports
  no verse, takes no lead when a person scrolls it, and does not prepare
  the link on opening. The chapter it returns to opens where the reader
  is, or on the verse whose choosing brought it back.
- **The way in is chrome, not part of a chapter's document**, so M2's keys,
  cache and gates are untouched. It is a line above the commentary naming
  core's `entryTitle`. It opens `entrySectionID`, or the list where there
  are several top-level sections. `CommentaryFrontMatterEntry` reads it once
  per read identity (round 3), so another chapter of the same book reads
  nothing. It shows above "No Commentary Here" too, and above "No Chapter
  Selected" while the reader has a book.
- **While away, a bar replaces the entry.** It holds:
  - "Back to <chapter>";
  - a contents menu, set in by `ancestors(of:).count`, the shown section
    ticked;
  - Previous and Next by `neighbours(of:)`.

  A section not found shows "Section Not Found" under that bar, never a
  blank pane.
- **A section's link opens its place**, by its own attribute. The link's
  address without the attribute, as a module's link could give it, opens
  nothing.
- **Built away from the main actor.** A place is read through the library,
  keyed by `frontMatterKey(of:style:)`, and taken from
  `CommentaryDocumentCache` or built detached. The last section stays up
  while the next is read.

### Item 3: search finds front matter and opens it

- **Every module search the Mac makes asks for front matter**:
  - Search's page of one kind and its page of every kind
    (`LibraryModel.searchModules`);
  - the palette.

  They take one constant (`CommentaryFrontMatterSearch.includesFrontMatter`),
  so the two cannot disagree. Core ranks front matter in the merge (0109).
- **A hit opens by its `place`, never by its `id`.**
  `CommentaryFrontMatterPlace(searchHit:)` is the one rule: a front-matter
  place, or nil for every other hit, which opens as it always has.
- **One route for Search and the palette.** `LibraryRoute.commentaryFrontMatter`
  makes the hit's commentary the pane's, sets the place, and opens the
  study pane on the commentary, as `.dictionary` opens the dictionary. A
  palette row for it opens no place of the reader's, so it offers no new
  tab or window.
- **Search's detail keeps the snippet** and offers "Open in Commentary".
- It lands as one commit. With the flag on and no route, the palette
  searched for the hit's own title.

### Fixed in Codex's second round

- **A verse chosen again brings the pane back.** Choosing the verse already
  selected, as Show Study Tools on it does, changes no verse number, so a
  change handler never saw it. Round 3 made this a rule (below).
- **Only the latest entry read publishes.** A, then B, then A again before
  the first A answered: the first read, let go of, cleared the entry the
  second asked for. Each `show` now takes a generation, and only the latest
  may publish. A read cancelled while latest publishes nothing, and the
  next `show` reads again.
- **The bar steps only through the book asked for.** While another book's
  place was read, the contents menu and arrows offered the last book's
  section ids in the new book. `CommentaryFrontMatterLoad.navigation(toward:)`
  gives the outline only where the load's commentary and book are the
  place's, by bytes; until then the bar shows Back alone.
- **M2's chapter key by bytes too.** `contentFingerprint(of pages:)` and
  `CommentaryModuleMedia`'s hash now take every text by its UTF-8 bytes: a
  note, a unit's stored blocks or a picture's file spelled composed or
  decomposed was the same chapter to Swift's hashing (its own commit,
  9f0ab0ef).

### Codex's third round: two rules in place of patches

Two kinds of finding had come back round after round, what ends "away" and
stale reads, so each is now one rule.

**Rule A: one way back, told why.** `StudyPaneState.returnToReader(because:)`
is the only thing that ends "away", and `CommentaryReturnReason` is the
whole list:
- `.back`, the bar's Back;
- `.commentaryPicked`, another commentary in the pane's picker;
- `.verseChosen(verse)`, a verse chosen on purpose, the one already
  selected included; the chapter lands on it, through
  `takeCommentaryLanding()`, not on the reader's top edge;
- M4's arrival at a passage a link opened is left as a seam.

These are not reasons, so they never end "away":
- Read Aloud's follow-along moving the focus verse by verse;
- scrolling;
- changing chapter;
- a tab put back where it was;
- a passage opened from Search, a link or history.

The change handler on the selected verse is gone: it could not tell a
choice from playback, and it missed a choice that changed nothing. A
verse's number that ends "away" keeps Commentary up, to show the chapter
(`TranslationReaderView.verseStudyTool`). Notes' compose and the lexicon
link still switch tools as before.

**Rule B: one read identity.** The entry's read and a page's read are keyed
by `CommentaryFrontMatterReadKey`:
- the commentary by its id's bytes;
- the book;
- the section, none for the entry;
- the installed file's revision (`CommentaryModuleRevision`: size,
  modification time, file number, read by `stat`).

`LibraryModel.commentaryRevisions` is read with the modules every time the
library is read again: after every install, removal, and sync pass that
brought something in. It is published only when it changes. A commentary
installed again over its own id is therefore read again, entry and page
alike, Back then reopening included. Two ids Swift takes for one are two
reads.

**Stand-ins.** The last document read stays up while the next is read only
when it is of the same commentary and book
(`CommentaryFrontMatterLoad.standsIn(for:)`). Another's is hidden behind
"Loading Front Matter…", so its section links cannot replace the place
asked for.

### Codex's fourth round: edges inside the rules

- **A landing is its chapter's.** `takeCommentaryLanding(inChapterOf:)`
  gives the verse only to a document whose verses are in its book and
  chapter. A chapter changed while away left the last chapter's document up
  while the new one was read, and that document took the landing.
- **A verse's words choose it, while front matter shows.** Today a single
  click in a verse's words selects nothing: it shows a highlight's controls
  where there is one. Choosing the verse on every such click would change
  ordinary reading, so the reader routes it only while the study pane is
  open on Commentary and that pane shows front matter.
  - The reader text view reports a single click that selected nothing,
    away from a highlight, through `didClickPlainly(at:)`.
  - `ReaderHighlightMarks.verseClicked` finds the verse whose own words
    were clicked. A verse number, a note's letter (links) and a companion
    translation's line give none.
  - The reader then takes it through `selectVerseFromReader`, so
    `.verseChosen`.
- **A return counts only where front matter was showing.**
  `returnToReader(because:preferredCommentaryID:installedCommentaryIDs:)`
  judges by `CommentaryPaneContent.showsFrontMatter`. A place another tab's
  choice of commentary had put out of sight is cleared, but nothing lands
  and no return is reported, so a verse's number opens Notes or Verse as it
  would.
- **The pane's commentary is the installed spelling.**
  `CommentaryPaneContent.activeCommentaryID` matches the preference by
  bytes, then by Swift's equality, then takes the first installed, and
  returns the installed id. Read keys are built from it.
- **Front matter has no tail.** A chapter's viewport-high room under its
  last passage, there for the reader's last verse to reach the top, is left
  off a front-matter document on show and on resize, so a short section
  does not scroll.

### Codex's fifth round

- **A verse's words choose its chapter too.** The click on a verse's words
  opens the chapter holding it first, as a verse's number does
  (`ReaderWorkspace.openChapter(holding:)`), so a later chapter of a plan's
  several becomes the reader's and the commentary's.
- **A later verse chosen clears a waiting landing.** Add Note on A while
  front matter shows queued a landing on A, and Notes took the pane. A verse
  B chosen after, with no place left to clear, now clears it, so Commentary
  follows the reader, never A.

## Review

Codex reviewed M3 in five rounds and the loop closed at the fifth:
- Round 1, item 1: two findings (fingerprint bytes, indent cap).
- Round 2, all of M3: three findings, plus M2's chapter key by bytes.
- Round 3: six findings in two recurring classes. These were fixed as two
  rules: one return function told why, and one read identity.
- Round 4: five edges inside those rules.
- Round 5: two narrow findings, rare, losing no data and changing no shape.
  The fixes landed with tests that bite, and no sixth round was run.

## Measurements

On this Mac under the build lock, no `swift-frontend` running (load 5.5
from other sessions), `LAMP_SCALE=1 CommentaryPaneMeasurementTests`, 5 runs
a width, means. Before is Mac 6425c270 (origin/main), after is item 1.

Item 1, the chapter fixtures (410 / 760 points), build and first layout:

| Fixture | buildMs before → after | wholeMs before → after | longestFragmentMs |
| --- | --- | --- | --- |
| (a) NIC 2.2 | 54.3 → 53.2 / 46.6 → 46.2 | 21.4 → 21.3 / 19.1 → 19.1 | 0.2 |
| (b) ESVSB 2.3 | 64.0 → 63.0 / 63.7 → 62.6 | 16.0 → 16.0 / 14.8 → 14.4 | 0.2 |
| (c) + figures | 73.5 → 73.0 / 73.3 → 72.9 | 74.2 → 72.5 / 68.9 → 68.4 | 20.8 → 20.4 |
| (d) + 24×40 | 96.8 → 96.0 / 96.7 → 96.0 | 218.6 → 218.7 / 217.6 → 216.5 | 132.3 → 132.2 |

The generalised writer costs a chapter nothing measurable.

New fixture (e), one front-matter section of 78,000 characters in 10
blocks with a 6-column, 14-row comparison table, as Chronicles' Key Themes:
buildMs 33.0 / 32.4, showMs 0.5, viewportMs 3.5 / 3.1, wholeMs 20.4 / 19.9,
longestFragmentMs 10.8 (the table's first measure, one main-thread slice).
It is cheaper than (b) and (c), the same code path with fewer paragraphs.

The three library reads (the book's 22 sections, the 84 KB section, the
media) on a scratch library: about 1.5 ms once the library has opened the
module. The first read after an install varied from 2.9 ms to 34 ms (the
section's own read, cold) across three sessions. One read for all three is
not worth asking core for.

Item 2, the way in: `CommentaryFrontMatterEntry` reads 22 sections in
0.36–0.43 ms, and the same book again reads nothing (0.001 ms, `reads` 1).
`theEntryIsReadOnceACommentaryAndBook` holds that a chapter of the same book
does no read.

Item 3, search, on 27 volumes (one a New Testament book), each with 22
front-matter sections and ten notes, every one holding the words. Five
runs, means, through `LampLibrary` as Search makes it:

| Words | One kind (250), off → on | Every kind (60), off → on | Front-matter hits of 250 |
| --- | --- | --- | --- |
| justified | 87.4 → 129.7 ms | 39.8 → 98.7 ms | 125 |
| faith law | 98.8 → 147.2 ms | 43.2 → 109.5 ms | 125 |

The flag costs 42–48 ms on one kind's page and 59–66 ms on the page of
every kind, where 594 sections match beside 270 notes. That is the worst
case: every section holds the words. It is inside Search's 250 ms typing
delay, but it is a cost, and core's merge (0109) is where it would be cut.

The pane's fixtures at the last commit, the suite run one test at a time:
(a)–(e) within 2% of item 1's numbers (e: buildMs 33.6 / 33.8, wholeMs
20.2 / 19.3, longestFragmentMs 10.8 / 10.7).

## Consequences

- The phone does not yet turn the search flag on; the Mac is the first app
  to search front matter.
- A front-matter hit opens its section from the top. Core gives a hit's
  place no anchor, and an anchor names a block id its author gave, so
  landing on the words found is not something a hit carries.

- Browsing front matter and returning keeps the chapter's place: the chapter is
  opened at the reader's verse, as a new chapter is.
- The place is not remembered across launches, and a section's scroll is
  not remembered.
- A reinstalled volume leaves the entry stale until the commentary or book
  changes, as on the phone.
- Browsing sections shares the chapter cache of six documents with
  chapters; a section built evicts the oldest chapter.
- A table's first measure is one main-thread slice, as in a chapter
  (0099).

## Rejected

- **A window of its own, as the book reader's.** The owner chose the pane
  (2026-12-01). The document does not depend on its host, so this stays
  open for a later window.
- **A local copy of the outline rules.** Core has them (0108).

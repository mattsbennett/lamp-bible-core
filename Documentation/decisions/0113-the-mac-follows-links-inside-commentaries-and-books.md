# 0113. The Mac follows links inside commentaries and books, and reads its commentary pane across numberings

Status: Accepted, 2026-12-01. Mac c52b7157..c3925562 on main (on 3219685d; rebased, so the shas
below are the branch's before the rebase): 0071bc20 (item 1), 75421230 (item 2), 07bd28c3 (Codex round 1
on items 1–2), 626daee9 (item 3), 956fb860 (item 4), 4f2efeb6 (item 5),
0085522e (Codex round 2), 3c91eb13 (Codex round 3), 2cd48319 (Codex
round 4) and 85595560 (Codex round 5). Held by:
`CommentaryNumberingTests`, `CommentaryPlaceTests`, `CommentaryAwayTests`,
`CommentaryOpeningTests`, `CommentaryLinkRequestTests`,
`BookTextLinkTests` and `BookAnchorSupportTests`.
Follows 0097 (the verse map, and that neither panel read by it), 0079 (no
commentary target followed yet; M4 turns targets on) and 0112 (the pane's
front matter and its "away" state); M4 of the rich-modules plan for the Mac.
Core: `LampLibrary.titleVerses(moduleID:)`, dcf3aa19.

## Context

Every commentary is keyed to the English scheme. A reader in another
numbering (the Septuagint, the original languages, the Vulgate, the Russian
schemes, or a translation's own departures) is at chapters and verses that
mean other passages there: the Septuagint's Psalm 50 is the English 51.
The Mac's commentary pane read `commentaryPages` by the reader's own
chapter number and synced by raw verse ids, so beside such a reader it
showed another psalm, and sent the reader English ids. 0097 gave both apps
the rules (`LampVersification.englishChapters`, `counterparts`,
`readerVerse`, `readerOpens`); the phone reads by them (P4), the Mac did not.

Links inside a commentary's text, its hosted blocks and a book's text name
notes, front-matter sections, blocks and passages
(`LampApplicationLink`), and core resolves them
(`LampLibrary.resolveCommentaryLink`). The Mac followed none but a book's
own places.

## Decision

### Item 1: the pane reads the English chapters the reader's chapter covers

- **One pure type holds a reader's numbering** (`CommentaryReaderNumbering`,
  in `LampBibleMacSupport`): its translation's `LampVersification` and the
  psalm titles it keeps as verse rows (`LampLibrary.titleVerses`, read
  together and kept by the translation's id and file revision, so a
  translation installed again under the same id is read again). It answers:
  - **the chapters shown** (`chaptersShown(book:chapter:)`): core's
    `englishChapters(covering:of:in:)`, which is the reader's own chapter
    for an English reader. A chapter the numbering lacks keeps its own
    number, as on the phone. The Septuagint's Psalm 50 shows [51], the
    original's Malachi 3 shows [3, 4], the Septuagint's Ezra 13 shows
    Nehemiah 3 and 4, and its Psalm 151 shows none.
  - **the verse map at a chapter** (`verseMapping(book:chapter:)`): nil
    where every verse there is its own English counterpart both ways, so
    the pane syncs by ids as it always has; else core's `counterparts` into
    English, and `readerVerse(forEnglish:through:in:loaded:holds:)` back,
    with the kept titles as `holds`.
- **The request is keyed on the chapters shown**
  (`CommentaryChapterRequest`), never on the raw chapter while the
  numbering is read: until then nothing is read, so no wrong psalm flashes.
  An English reader's request is today's, field for field.
- **One `commentaryPages` call per chapter**, each in its own book, read with
  `includingEarlierPassages` only for chapters another numbering covers (the
  phone's rule: covered chapters need not run on). The volume's media are
  read for each book the pages are in.
- **One outline over the joined pages.** Each commentary's pages go into one
  `LampCommentaryOutline` (`add(_:)`), each unit once by `LampExactID`, and
  `rows(of:)` is made once. An English reader's single page is drawn as
  before.
- **The document's key names the reader's chapter** (`Key.reader`) only
  where the chapters drawn are not its own; an English reader's key is
  today's. The landing M3 carries back from front matter, a reader's verse,
  is asked for by that chapter.
- **Sync.** The pane's coordinator maps every verse the reader sends (its
  top edge, its selection, the landing) to its first English counterpart
  before `target(for:)`; one with none moves nothing. Every row it reports
  or adopts is mapped back by `readerVerse` among the verses the reader has
  loaded (its whole chapter: no reading loads part of one); nil reports
  nothing.
- **Tests** (`CommentaryNumberingTests`): the chapters shown; an English
  reader's request and document key equal to today's; a unit on two pages
  drawn once; 0097's cases (Isaiah 63:19 in the Russian numbering,
  Joel 2:18–32 beside the Septuagint's Joel 3, Romans 16:25 not loaded) and
  a title kept as a row; a hosted pane beside the Septuagint's Psalm 50 that
  follows by the map and never reports an English id; a landing taken by
  the reader's chapter; the read on a scratch library. Each was broken and
  seen to fail. The hosted test drives the coordinator, not the SwiftUI
  view that hands it the sync.
- **Measured** on this Mac under the build lock, quiet (load under 5, no
  compiler running). Base and item 1 were run interleaved, twice each, with
  5 runs per mean.
  - Fixtures (a)–(e) are unchanged within noise.
  - The numbering, once a chapter: 0.32–0.35 ms for the Septuagint's
    Psalm 118 (the English 119, 176 verses), 0.06 ms for its 119, and
    0.18 ms for a chapter numbered alike, walked whole both ways.
  - Each reader-anchor event: 0.0016 ms reader to row and 0.03 ms row to
    reader. That is far under a frame, so there is no table per chapter.
  - Two pages against one (the original's Malachi 3 against the English):
    read 5.0 against 2.6 ms, and build 24 against 12 ms.

### Item 2: a link read as a place, and where a place is in a document

No visible change.

- **`CommentaryPlace`** (Support) is M3's front-matter place with a block,
  or a note (`CommentaryNotePlace`): module, book, the chapter whose page
  lists it (none for a unit filed under none), the stored unit id, the
  block, and its passage. Ids are compared by bytes; the passage is not
  part of a place's identity.
- **One read** (`CommentaryLinkReader.read`) over
  `LampLibrary.resolveCommentaryLink`. It answers a place, a passage, a
  missing section, or nothing.
  - Installed ids are matched by bytes.
  - A note link to a commentary not installed opens its passage, as the
    phone's `notInstalled` does (the library answers nil there). Front
    matter there opens nothing.
  - A NUL in a key is nothing.
  - A block lands on its own row (`block?.row ?? row`), which may be filed
    under another chapter.
- **Where a place is** (`CommentaryDocument.Places`, `location(of:)`):
  - a unit is at its row, and a unit folded into a row's outline path is
    at that row;
  - a block is where its first piece is drawn; `BlockPiece` carries its
    block's index before the draws filter, the index an anchor names;
  - a block that draws nothing lands on the next piece drawn (else the
    last before it, else the row);
  - front-matter documents record the same for the section drawn.
- **A figure's child is landed on** (built in Codex's fourth round; the
  plan had left it out). `location(of:)` gives the figure's attachment, and
  `child(of:)` keeps `LampBlockAnchor.child` for notes and front matter.
  The hosted figure reports each child's top within its view
  (`bookFigureChildTop`, kept on the attachment as `childTops`). The landing
  scrolls to the attachment's top plus the child's, and the pin is put back
  when a child reports later.
- **Tests** (`CommentaryPlaceTests`) use a 2.3 volume compiled into a
  scratch library. They cover:
  - two units on one passage, told apart by `unit` and by suffix, and the
    second of two rows at one verse, which landing by verse cannot reach;
  - an anchor in a child row filed under the next chapter;
  - a block that draws nothing;
  - ids composed and decomposed;
  - not installed, a missing section, and a NUL;
  - an unfiled unit;
  - front-matter blocks;
  - a folded unit.

  Each fix was broken and its test seen to fail.
- **Measured** with 5 runs:
  - Fixtures unchanged within noise.
  - A link resolved through the library on a 200-section volume: 0.3–0.7 ms
    warm, and 1.7–1.9 ms on the library's first read of the module. The
    worst case reads every row below.

### Fixed in Codex's first round (items 1–2)

- **A sync that arrives late re-places the pane.** Switching English to the
  Septuagint at Exodus 8 keeps the same commentary document. When the
  numbering arrived after the reader had reported its place, nothing replayed
  that place by the new map. `CommentaryReaderSync` now names what it was
  worked out for (`source`), and the coordinator places the pane again
  where the reader is when the sync changes (`update(readerSync:)`,
  `readerSyncDidChange`).
- **Loaded is what the reader shows.** A plan reading draws only its range,
  so the sync's verses are `ReaderWorkspace.displayedVerseIDs`: the plan
  reading's in this translation, else the chapter's. Beside the
  Septuagint's Psalm 50:10–15, a note on the English 51:5–12 now goes to
  50:10, not to 50:7, which the reading leaves out.
- **Every counterpart before the row before.** The Vulgate's Isaiah 9:20 is
  the English 9:20 and 9:21, so the pane takes the first counterpart a row
  covers (`target(forAny:)`) before falling back. With notes on 9:19 and
  9:21, it shows 9:21's.
- **A front-matter place only in the section drawn.** `location(of:)` checks
  the section by bytes against the one drawn (`Places.section`), or the
  book's top against a top document. The section before, still up while
  the next is read, is no landing.
- **The entry is the mapped book's.** Where the chapters shown are in one
  book (`CommentaryChapterRequest.entryBook`), the front-matter entry is
  that book's: the Septuagint's Ezra 13 offers Nehemiah's.

### Item 3: links open in the pane, and the pane goes away to a note's page

The owner's calls (2026-12-01):

- a note link in the pane moves only the pane;
- away ends on M3's reasons plus the reader arriving;
- a see-note citation opens the note.

Taken as recommended: M3's bar for away, and the link's commentary is the
pane's only while away.

- **The policy** (`CommentaryLink`) gains `.place(link, web:)`, built from a
  link's target or a see-note citation's note target, as a place a URL can
  carry: a note, front matter, a block in either, or a book's section.
  The order is footnote, place, passage, web.
- **One encoding.** The pane's text and a block's text
  (`BookTextLink.url(containingKind: "commentary")`) both write
  `BookTextLink.place(…).url`. The pane's `clickedOnLink` reads it back, and
  an address naming no real place opens nothing. Hosted blocks and the note
  popover open places through `BookLinkActions`, as the text does.
- **Home or away.** `StudyPaneState.commentaryPlace` is a `CommentaryPlace`.
  `CommentaryPaneContent.resolve` takes the chapters shown:
  - a note filed under one of them, in the commentary the preference names,
    is at home: the pane scrolls to it and still follows the reader;
  - any other note is `.away`: its own page (its chapter, or the page of no
    chapter) is read and drawn apart from the reader (`Key.away`,
    `standsApart`).
- **The bar while away:**
  - "Back to <reader's chapter>";
  - the place's name ("Malachi 4", or "Malachi" for the page of no chapter);
  - "Open in Reader", shown only where `readerOpens` gives a place in the
    reader's translation.

  There is no contents menu, and no previous or next.
- **What ends away:** M3's reasons (Back, another commentary picked, a verse
  chosen) and `.readerArrived`. The reader arriving at a chapter that shows
  the note, in the home commentary, takes the pane home landed on it
  (`readerShows`). Any other chapter change does not; this differs from the
  phone.
- **The link's commentary is the pane's only while away** (the owner's call,
  amending M3). A place shows while its commentary is installed, whichever
  the preference names, and the picker shows it. Only the picker writes the
  preference; M3's route no longer does (item 4). M3's tests that a
  preference hid a place flipped.
- **A landing** (`CommentaryPlaceLanding`) is serial. It is made once, by the
  first document up that draws the place, after the reader's position that
  document opened at, so it takes precedence. It is not made again on
  return. While the landed row covers the reader's verse, the reader's scroll
  link does not take the pane off it: the second of two notes at one verse
  stays up.
- **The last link wins** (`BookPlaceLookups.isLatest`):
  - a passage the resolver gives (no note found, or the commentary not
    installed) opens the existing preview;
  - a missing section shows M3's "Section Not Found";
  - a book's section opens in Books through `ReaderReferenceActions.openPlace`
    (decision 7).
- **Edges:**
  - A landing whose place no document draws (a unit that draws nothing)
    waits until another link, a verse chosen or a return clears it.
  - Away pages share the six-document cache.
- **Tests** (`CommentaryAwayTests`, plus flips):
  - the policy table;
  - home against away, with the phone's cases (the original's Malachi 3
    holds a Malachi 4 note; the Septuagint's Psalm 50 holds 51's note but
    not 50's);
  - the events that end away;
  - a landing made once, and held against its own verse;
  - a landing waiting for its own document;
  - an away page that neither follows nor reports;
  - a forged `lamp-book://place` that opens nothing.

  Each fix was broken and its test seen to fail. The hosted tests drive the
  coordinator; the inspector's SwiftUI wiring (the bar, the away read,
  `openPlace`) is not under test.
- **Measured** (this Mac, quiet, interleaved with base, 5 runs):
  - fixtures (a)–(e) unchanged within noise;
  - a link resolved through the library, 0.3–0.6 ms;
  - a click to a note away, on a 400-unit page of 1,400 blocks:
    resolve 0.6–1.0 ms, page read 31–36 ms, build 253–258 ms (off the main
    thread), 286–296 ms in all. The build of a page that large dominates.

### Item 4: the reader, the address from outside, and Open in Commentary

- **`LampDeepLink.commentary(link)`** for a note or front matter. The Mac's
  verse-0 copy (`readerReference(forNoteAt:)`) is gone.
- **`LibraryRoute.commentary(link)`** replaces `.commentaryFrontMatter`.
  `CommentaryLinkOpening.opening` reads core's resolver:
  - a note: the reader at `readerOpens` in the tab's translation, with the
    titles it keeps as `holds`, and staying where it is when that is nil;
    the pane at the note, away until the reader's chapter shows it, then
    home and landed on it;
  - front matter: the pane there;
  - a passage, or a commentary not installed: the reader there.

  The last link followed wins.
- **Search:** a note's hit offers Open in Commentary by its `place`.
- **Tests** (`CommentaryOpeningTests`):
  - a psalm title with and without a verse-0 row, and the Septuagint's
    title;
  - a passage the translation lacks;
  - outside links to a note, to front matter and to a commentary not
    installed, and Search's hit, on a scratch library.

  The root's route itself is SwiftUI and is not under test.

### Item 5: books

The owner's call: a book's commentary link opens this window's Reader at the
passage, with the study pane landed on the note.

- **`BookTextLink`** keeps commentary places in a book's text. A see-note
  citation is a place whose fallback is its own preview, so a note the
  resolver does not find opens the passage as before.
- **`BookPlaceRoute.commentary`.** Books read core's resolver. Where it finds a
  place, the link goes through `LibraryRoute.commentary`: the reader at the
  passage by `readerOpens`, the pane landed on the note. Else the fallback
  opens: a citation's preview, or a link's web address.
- **The standalone book window** sends the link to a library window by the
  app's own address. Which window takes it has not been checked by a run.
- **`LampBlockAnchor.find` replaces `BookAnchor.find` and `BookAnchorIDs`**, with
  the tests retargeted. An empty anchor still opens the section's top.
- **Flipped tests:**
  - `aLinkToACommentaryGoesNowhere` (now `…IsTheCommentarys`);
  - the book's citation test;
  - `aLinkToACommentaryOpensOnlyItsAddress` (now `…IsAPlace`);
  - the overlap test.

  `aNoteLinkIsNotRead` holds as it was: the old `lamp-book://note` form stays
  unread.

## Left out

- A note popover or sheet host.
- A back stack of places.
- Landing a search hit on its words.
- A place remembered across launches.
- Commentary links in writings.
- The agent's tools.
- The five English-only verses.

## Closing

- To Accepted at push, with the commit range.
- Ask core's session to update the hand-off line and 0097's follow-up.
- M3's draft line ("landing on the words found is M4's, with anchors")
  should change before 0112 is read as promising it.

### Fixed in Codex's second round (all of M4)

- **One request per commentary link** (`CommentaryLinkRoute`). A link Lamp
  is opened with, Search's Open in Commentary, a book's link and the pane's
  Open in Reader all follow one request:
  - it waits until the library's first read has published what is
    installed and the reader tabs are back, then reads against that list,
    so a launch link to an installed commentary is no longer read as "not
    installed" (P1);
  - it is bound to the tab on screen then, and lands nowhere if that tab is
    no longer on screen;
  - each tab's pane keeps its links' generations (`beginLink`,
    `isLatestLink`). A newer link, Back, another commentary, a verse chosen
    or another kind of link followed (`supersedeLinks`, and every return
    but `.readerArrived`) overtakes one still being read. The pane's own
    links go through the same generations.
- **One rule for whether the reader can show a passage**
  (`CommentaryReaderNumbering.readerMove`). It decides both whether Open in
  Reader is offered and whether a link moves the reader:
  - the translation must have a verse for the passage (`readerOpens`) and
    hold its book and chapter (its books' chapter counts), so an
    English-numbered New Testament offers nothing for a Genesis note;
  - where a plan reading on screen holds no reading with the verse, the
    reader leaves plan mode first. This is Exit Plan Mode's path
    (`planReadingMode = nil`), then the ordinary `openReference`. A reading
    that holds the verse is moved within, by the existing
    `updateActivePlanReading`.

  The note opens in the pane either way. `CommentaryLinkOpening` now
  carries this move.
- **A preview in the reader's numbering** (`CommentaryPreview.passage`). A
  passage the resolver gives is previewed by `readerOpens`, so the
  Septuagint previews the English Psalm 51:1 as its 50:3. One the
  translation has no verse for falls to the link's own way.
- **Home is where the document draws the note.** `isHome` asks whether the
  home document for the reader's chapter draws the unit (`location(of:)`),
  and falls back to the filed chapter only until that document is up. The
  Russian Romans 14 draws a note filed under 15 that runs into 16, so a
  link to it stays home. The pane asks again when the document is built.
- **A book's section is read before Books opens** (`CommentaryBookLink.opens`,
  through `BookPlaceRoute.opening`). A section that has gone opens the
  link's web address.
- **A chosen verse kept when the document and the sync arrive together.**
  The coordinator applies an update in one order
  (`apply(document:readerSync:focusedReference:landing:)`). It does not
  place the pane again for a changed sync when a new document has just
  opened, because doing so lost the verse a return chose.
- **The figure child** was raised again as a P2 and held out then. Round 4
  built it (below).
- **Tests** (`CommentaryLinkRequestTests`, plus the opening tests moved to
  the move): a link before the library's first read, a tab switched while
  it is read, Back and the other reasons while it is read, the reader
  moving only where it can show the passage (coverage, and a plan),
  previews, home by the drawn document, a book's missing section, and a
  chosen verse kept. Each fix was broken and its test seen to fail. The
  route is driven through its window of closures. The root's real window
  (its wait for `hasReadLibrary` and the restored tabs, and its plan state)
  is SwiftUI, and is not under test.

### Fixed in Codex's third round

Every entry point, where it starts and where it applies:

| Entry point | Reads the link | Applies the result |
|---|---|---|
| The pane's text, its hosted blocks and its note popover | the inspector's `openPlace` | the pane |
| A book's section linked from a commentary | `CommentaryBookLink.opens` | Books |
| Open in Reader | none: the note is already read | `CommentaryLinkRoute` |
| Search's Open in Commentary, the palette, a link Lamp is opened with | `CommentaryLinkRoute` | the reader and pane |
| A book's link in Books | Books' `openPlace` | `CommentaryLinkRoute`, as `.destination` |
| A book's link in the standalone book window | sent by the app's own address | a library window's route |

Each link is read once, under one token, and the pane's links carry that
token through to where they apply. Across windows the link is read once
in each.

- **Books.** Books reads the link under its own lookup, then hands the
  destination to the route as `.destination`. Its lookup stays the
  request's token (`origin`) through the reader's move, so another link
  followed in Books, or Books left, drops it. The standalone book window
  still sends the link to a library window by the app's own address.
- **A pane's link needs its tab on screen.** It must be the latest link
  and its tab must be on screen (`StudyPaneState.isLinkWanted`) before a
  Books or commentary result is applied.
- **Coverage for the captured translation.** The route reads the books of
  the translation it captured (`LampLibrary.translationBooks`), never the
  reader's `books`, which lag a switch. It moves the reader only while
  that translation is still selected. The pane still goes to the note.
- **A see-note citation carries its own passage.** `CommentaryLink.place`
  for a citation carries the cited passage's address as its fallback
  (`BookTextLink.citedPassage`). Where no note opens, or the link cannot
  be read, that passage is previewed, not the target's. This holds in
  the pane's text, in hosted blocks (`BookLinkActions.openCitation`) and
  in the note popover.
- **The preview gets the passage and its translation together.**
  `CommentaryPreview.target` hands the popover the mapped passage and the
  reader's translation id (`ScriptureReferencePopover.translationID`).
  The popover reads only that translation and never the one selected
  apart from it.
- **One home check.** `CommentaryPaneContent.resolve` takes the same
  document-aware answer (`drawn`) as the state's transitions. A note the
  home document does not draw is away, though its chapter is shown, as a
  commentary installed again with a new note in the cached chapter has
  it. Its page is read and landed on.
- **A see-note citation counts as drawn.** `unlinked` counts the cited
  passage of a see-note link as drawn, so the same reference in a unit's
  stored links is not appended again.
- **Tests** (`CommentaryLinkRequestTests` and `CommentaryAwayTests`). Each
  fix was broken and its test seen to fail. The tests cover:
  - a book's lookup as the token, with the resolve slowed;
  - a pane's link needing its tab on screen;
  - coverage for the captured translation;
  - a see-note citation's own passage, through the pane's click and the
    count of what is drawn;
  - the preview's translation, at the popover's seam;
  - a note the home document lacks.

### Fixed in Codex's fourth round

- **A figure's child is landed on**, as the Books reader lands on one.
  - The Books reader scrolls a `ScrollViewReader` to the child's id
    (`BookAnchorChildScrollID`).
  - The pane's figure is a hosted view in one attachment, so the figure
    reports each child's top in its own coordinate space instead
    (`bookFigureChildTop`, with `BookFigureView` as Books draws it).
  - The pane scrolls to the attachment's top plus that child's top, and
    `pinNeedsPlacing` puts the pin back when a child reports after the
    landing.
- **A see-note citation's own passage is mapped.** Where no note opens, the
  citation's passage is previewed through `CommentaryPreview.fallback`, in
  the reader's numbering and translation. Beside the Septuagint, a citation
  of the English Psalm 51:1 previews its 50:3. The resolver's passage is
  previewed only where no citation gives one.
- **Books takes its tab and token at the click.** `CommentaryLinkRoute.begin`
  is called at the click, before the link is read, and the `Pending` is
  carried through the read to `follow(…, pending:)`. A newer link begun
  meanwhile wins, and no new token is taken after the read.
- **Every section choice overtakes a link.** The contents menu, Previous and
  Next go through the same helper as inline section links, and the
  state's `showCommentary(_: CommentaryFrontMatterPlace)` calls
  `supersedeLinks()`.
- **Tests** (`CommentaryLinkRequestTests`): each fix was broken and its test
  seen to fail. The tests cover:
  - a figure's last child landed on, with its top set as the view reports
    it and reported again later (hosted; the SwiftUI report itself is not
    under test);
  - a citation's mapped fallback;
  - Books' token taken at the click;
  - a section chosen overtaking a link.

### Fixed in Codex's fifth round

- **A blank tab opens the passage.** Where the tab has no translation, the
  route takes the one the ordinary passage route opens in: the library's
  selected translation, else the first (`Window.defaultTranslation`).
- **An away note waits for the home document.** `readerShows` and
  `resolve` keep a place away (`isHome(…, confirmed: true)`) until the
  home document up says it draws the note. A chapter cached before the
  commentary was installed again may not, and its away page then stays.
  A link's first judgement still falls back on the filed chapter until a
  document is up.
- **An unmappable citation previews nothing.** `CommentaryPreview.fallbackAction`
  previews the citation's passage in the reader's numbering. Where that
  numbering has none (the Septuagint's Genesis 35:21) it shows nothing,
  never the raw English reference. A resolver's passage with no verse
  there goes the link's own way: its web address, if it has one.
- **Figure children's tops per pane.** They are kept by text layout
  manager, held weakly (`setChildTop`, `childTop`), as live heights are,
  so two panes at two widths keep their own.
- **Links in the order they arrived.** Each link takes its place in the
  window's order as it arrives (`CommentaryLinkArrivals`), before it waits
  for the window to be ready. A launch link still waiting is overtaken by
  a newer one, and it takes no token when it wakes. Books' click takes
  its place at the click.
- **Tests** (`CommentaryLinkRequestTests`): each fix was broken and its
  test seen to fail. They cover a blank tab, an away note waiting for the
  home document (the reinstall case), an unmappable citation, child tops
  per pane, and arrival order with a launch link held waiting.

## Review

Codex reviewed M4 in five rounds, base 0e7cf051:

| Round | Head | What it found | Fixed in |
|---|---|---|---|
| 1 | items 1–2 | four P2s, two P3s | 07bd28c3 |
| 2 | 4f2efeb6 | one P1, eight P2s, two P3s | 0085522e |
| 3 | 0085522e | seven P2s, a P3 | 3c91eb13 |
| 4 | 3c91eb13 | three P2s, a P3 | 2cd48319 |
| 5 | 2cd48319 | three P2s, two P3s | 85595560 |

The figure child was raised in rounds 1 to 3 and held out as the plan's
"Left out". It was built in round 4. The loop closes at five rounds by the
coordinator's call. The record is Accepted, and is numbered when it is
pushed to core.

The full suite's failures in rounds 2 to 4 were timeouts under full load:
`TipTapPageTextTests` and, once, `LampAnimationRendererTests`. Each passed
when its suite was rerun alone. They touch no M4 code.
At round 5's head the full suite passed: 2,433 tests in 270 suites.

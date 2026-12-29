# 0074. Core reads a commentary once for every reader: its pages, its rows, a unit's parts and where a link opens

Status: Accepted, 2026-11-29. Step 6 of `../RichModulesPlan.md` (0029), after
6a (0073): core aaa3d77 (6.3), 9c8d06b and e058c39 (6.2), 7861651 (6.5),
37d7d5f (6.1), 9d6c8e1 (6.4), 1820e7a (the book index), 5216ea7 (the
library's reads), e194675 and d501347 (6.7a), ea6a8a8 and 07a4201
(`verseLabel`), 26e13b5 (one rule for what draws), 8dae4ad (6.7b),
3711bc7 (every untitled row labelled, and the library's link resolver),
789cf12 and 7daa065 (a resolved row's passage, read exactly), 6873188
(6.6), afe4d5b (a blank title labelled by its verses) and d48d565 (a
passage named in another numbering). Held by `LampCommentaryReaderTests`,
`CommentaryStoredBodyTests`, `LampCommentaryFrontMatterReaderTests`,
`LampCommentaryFrontMatterSearchTests`, `LampBookMediaFilesTests`,
`LampBookSectionIndexTests`, `LampBookDrawnCitationsTests`,
`LampVersificationTests`, `LampBlockAnchorTests` and the
`LampApplicationLinkTests` matrix. Planned by Fable, built by Opus agents a
commit at a time, each reviewed by Codex until a round found only minor
edges. No longer current, since step 7 (0075): a commentary's pictures now
sync, and core builds the phone's folders (`CommentaryMediaCache/<module>`),
where the media decision below says nothing syncs yet and the phone hands
in its own. The follow-ups below still open are gathered in the plan's
"Open follow-ups".

## Context

Steps 4 and 5 stored a 2.3 commentary: blocks, declared ids, media lists,
front matter as rows. No reader used them. Commentary was read three ways.
The agent had a private outline in `LampAgentLibrary`. The phone folded
headings in `ToolPanelView.commentaryItems` and the Mac in
`CommentaryPiece.pieces`, and the three meant three things by "title only".
Each app chose for itself which column a unit's body was in, and each turned
a passage link into a verse its own way, with the faults the plan listed:
the fallback from a psalm's title to verse 1 skipped a translation that
keeps the title as a verse-0 row, and the passage was never mapped into the
reading translation's numbering. A unit could not be opened by its declared
id or an anchor at all.

## Decision

- **One page reader and one outline, in core, for both apps and the
  agent.** `LampCommentaryReader.page` reads one module's chapter from a
  volume's file, a series file or a database of several modules, scoped by
  `module_id` where the table has it. A page lists the units above it that
  it lacks as `ancestors`, beside its units and never among them, since a
  2.3 unit is filed by its own verse and its section may start a chapter
  earlier. `hasChildren` is asked of the whole module, so a passage whose
  only child is filed a chapter later is no heading. `LampCommentaryOutline`
  left the agent and became public: `sections(above:)`, `isHeading`,
  `hasText` and `rows(of:)`. Three copies had already come to disagree, so
  the rule now has one. `LampLibrary.commentaryPages` gives the pages
  to an app without a `Database`.
- **Sibling headings no longer fold.** A title-only row joins the next
  row's trail only where it is that row's ancestor by `parent_id`, and not
  past a titled ancestor the rows lack. Folding any two adjacent title-only
  rows, as both apps did, read the first of two sibling sections as the
  second's parent. The owner chose two rows on 2026-11-29: 919 of NIC's
  1,057 adjacent title-only pairs are siblings, and each had been folded
  into one trail.
- **Both panels draw rows in printed order** (owner, 2026-11-29): the
  page's order, `order_index`. `rows(of:)` takes the units in the order
  drawn, once over the whole list, and core has no display-order sort. The
  Mac drew by verse before.
- **`Row.opening` names the sections a list starts inside, by unit id.**
  Each row opens with the titles of its ancestors that the rows lack and no
  earlier row opened with, so a page or a range names each section it
  starts inside once, at the first row drawn under it. Two units of one
  title are two sections: NIC repeats titles such as "Text, Exposition,
  and Notes" in every pericope.
- **A unit is drawn from its stored row.** A page's unit carries its stored
  columns. `LampCommentaryStoredBody` is the one statement of which column
  a unit's blocks stand in for: a section's introduction, any other unit's
  commentary. The compiler places the older reader's copy by it, and a
  reader leaves that column out by it. `storedParts` gives what a reader
  draws in order: the blocks in that column's place, or the column's text
  where no block draws. `notes` reads the row's notes as a book section's
  are, each note's legacy-encoded words first read as Unicode.
  `footnoteNumbers` numbers them from 1 in stored order, an id given twice
  keeping its first number, for both readers to pass to the resolver.
  `verseLabel` is the line at the head of a row: the title, or else the
  unit's verses, `v. 5`, `vv. 5–7`, or `vv. 21:1–22:1` across chapters,
  for a unit of any kind. The Mac took it in place of its run headings.
  First built as the phone's rule, which labelled only verse notes; the
  owner extended it to every untitled unit on 2026-11-29, since NIC's
  untitled pericopes left 120 of Mark 1's 144 rows unlabelled (3711bc7).
  A title of only spaces or line breaks is no title, and the row is
  labelled by its verses (afe4d5b).
  A reader that holds a stored row rather than a unit, as the phone's
  search sheet does, gets the same label from
  `LampCommentaryUnit.verseLabel(title:unitType:startReference:endReference:suffix:)`
  (07a4201), which the property calls.
  Left to each app, an app that chose another column would draw a note's
  words twice.
- **A footnote span names its note by `id` too.** `LampBookAnnotation`'s
  decoder reads a footnote span's `id` as its `data.footnoteId` where the
  data names none, since a plain 2.3 text may cite a note so (Rule A). A
  Strong's span may give its key as its `id` in the same way. The model
  gained no `id` field, so one on a block annotation is still reported as
  unread.
- **One exhaustive rule for whether a block draws.**
  `LampBookDrawnText.draws(_:)` decides it by kind, in a switch with no
  default, by what both apps' block views draw. A divider, a picture and a
  recording draw on their own. A list draws if it has an item, a table if
  core's grid has a slot or its legend a titled entry, a figure if a part
  or child draws or it falls back to its stored words, and text if it has
  words or a marker. `hasBlocks`, `storedParts`, the anchor resolver, a
  book figure's fallback (`drawsContentInstead`) and the section index all
  ask it, so a reader, search and the index give one answer.
- **Front matter is read, and searched where asked.** `LampCommentaryReader`
  gives a module's front-matter books, a book's sections without blocks, one
  section with them, and its media, each scoped to the module and reading
  a file from before step 4 as none. A section names its parent by the
  parent's section id, never by the row id, which a rebuild can
  change. 6.6's
  `LampModuleSearch.commentaryFrontMatter` searches the sections by their
  index, or in Swift with accents folded where the index can't answer: each
  term in the title or the text, and a quoted phrase whole within one of
  them (`LampSearchQuery.matchesWordPrefixes(inAnyOf:)`), not run across the
  two.
  `LampModuleSearchRequest.includesCommentaryFrontMatter` is false by
  default: a commentary hit's `id` is a unit's row id, and the phone opens
  its sheet by it, so an app asks for front-matter hits only once it can
  open a section. A commentary hit carries `place`, the link it opens:
  a unit's passage, suffix and declared id, or a section's book and id. It
  is given only where `LampCommentaryReader.resolve` opens the hit's own
  row, its id the same bytes, since a chapter's introduction can share its
  address with a note on verse 1. A section's snippet is read from the row
  its link opens, by the resolver's own lookup (`sectionCondition`).
  Every search's module scope, for units too, matches the module id by
  its bytes, and a row whose id holds a NUL is passed over, as the
  resolver passes it over.
- **A commentary's media folders are by kind.** `LampBookMediaFiles.Folders`
  carries its kind, a book by default, and a lookup keeps that kind's rule
  for names. A commentary's names are one plain name, checked by the
  compiler's rule (`isPlainMediaPath`), now in one place. The Mac keeps a
  commentary's pictures in `Media/Commentaries/<module>`, which joins the
  reserved media folders; the phone hands in its own folders. Nothing of a
  commentary's syncs yet: that is step 7. A copied
  `LampCommentaryMediaFiles` was rejected, since the book rules took several
  review rounds to get right.
- **One resolver for every commentary link, and one walk over block ids.**
  `LampCommentaryReader.resolve` answers which row a link opens and which
  block its anchor names. With `unit`, it opens the unit at `sv` declaring
  that id. Without, it opens the unit on exactly the link's passage: a
  verse note, then a pericope, then a section, a chapter's introduction
  last. Where nothing matches, it opens the passage, as before. A
  front-matter link opens the section by book and id, and nothing where the
  module holds none. An anchor is looked for in the row found and then the
  rows below it in order, among the blocks a reader draws of each. A
  resolved unit's row carries its passage, `LinkedRow.startReference` and
  `endReference` (its `sv` and `ev`, nil for front matter), so a reader
  opens it without reading a page to find it (789cf12). They, and the
  row's book and chapter, are read as whole numbers only, a fractional
  value as none (7daa065). Every read is
  scoped to the link's module. An app that holds no `Database`
  asks `LampLibrary.resolveCommentaryLink`, which resolves through the
  library's queue in the commentary the link names. `LampBlockAnchor` is
  the one walk
  over block ids, a block's own then its figure's children's. The resolver
  finds anchors by it, and the compiler's duplicate-id check reads ids
  through it.
- **Ids are compared by their bytes.** `LampExactID` is the rule for unit,
  declared, section and block ids and the outline's keys, as SQLite and the
  stored JSON hold them. The resolver compares every id in SQL with
  `COLLATE BINARY`, whatever a file declares. Swift's `String` took a
  parent whose id differed from a page unit's only in Unicode form for that
  unit, and a link to one of two such ids could open the other. A link whose module, unit, section or
  suffix holds a NUL is refused, since SQLite binds only the text before
  it. The compiler's duplicate block-id check alone stays canonical, on
  purpose, so it still refuses two block ids that differ only in Unicode
  form.
- **A verse link's numbering is the translation it names** (settled with
  the phone, 2026-11-29). A link that names a translation
  (`?translation=X`) gives its reference in X's own numbering, and opens in
  X unmapped. A link that names none, and every commentary passage, is in
  English numbering and opens through the rule below into the reading
  translation. Mapping a reference already in X's numbering would move it
  a second time.
- **A passage opens by Fable's rule.**
  `LampVersification.readerOpens(_:through:from:in:holds:)` maps a
  passage into the reading translation, for both apps. `from` is the
  numbering the passage is named in, English by default, as every link
  names one; a caller holding a verse in another numbering, such as a
  Hebrew word's place in the original's, passes that (d48d565). The rule,
  said for English:
  - A verse is real only if the scheme's data says so, with the
    Septuagint's 301 omission lines parsed. A mistyped verse opens nothing.
  - Two verses are counterparts only if they share a key, and the relation
    reads the same from either side.
  - A range keeps its end only where its counterparts, in order, are
    exactly the translation's run from first to last. Otherwise the start
    opens alone, so verses the passage doesn't name drop the end (the
    Vulgate's Daniel 3:23–4:4 opens 3:23).
  - A psalm's title opens verse 1 only where the translation keeps no
    verse-0 row, and a verse 0 the source numbering doesn't title is its
    chapter's head, opening where the chapter's first verse does: Joel 3:0
    opens the original's 4:1, and the Septuagint's 1 Samuel 18:0, whose
    chapter has no verse 1, opens where its first verse, 18:6, does.

  English Psalm 51:1 opens the Septuagint's (Brenton's) 50:3, and a passage
  that is only its title opens 50:1–50:2. English Isaiah 64:1 is now itself
  in English, not 64:2.

Rejected, and wrong answers on the way:

- **Checking a writing's footnotes field** (6a's second commit). It was
  built and taken out after three review rounds, each finding another link
  it judged that no reader draws (0073).
- **The plan's Brenton sentence as a rule.** "With Brenton selected, a note
  on Psalm 51:1 opens Brenton's 51:1, not its 50:3" describes the old
  copies' bug. Read as the rule, it has the direction backwards: the
  English 51:1 is the original's 51:3, which is the Septuagint's 50:3.
  `LampVersificationTests` caught it by pinning 50:3, and the plan now
  states the rule.
- **A separate branch for an English-numbered target.** Two Codex rounds on
  6.7a each found one more case of a single class, fixed a case at a time.
  Fable's rule replaced the fixes with one mapping for every translation,
  and the branch went with them (d501347).
- **A section index that re-derived the resolver.** The book index placed
  citations by its own rule and listed notes no one could open, out of
  order, twice. It now reads them from `LampBookTextResolver.drawnCitations`,
  the resolver's own output (1820e7a). Resolving every cited text cost
  about 70 ms on one Eureka chapter, so a text without overlapping spans of
  one kind takes a fast path on the resolver's own bounds, and a
  differential holds the two equal (`LampBookDrawnCitationsTests`). None
  of 37,264 bundled texts checked has an overlap.
- **Deciding whether a unit's blocks draw by their text, a case at a
  time.** 6.1 counted a non-empty block list, so one empty paragraph was a
  body. Judged by text, a divider drew nothing, and so had a picture in a
  figure. A figure's fallback counted any child, so a legacy figure whose
  only child was an empty list drew blank on the Mac while search kept its
  words. Codex found the four cases one after another. The rule is now
  exhaustive by kind (e058c39, 26e13b5), and a kind added does not build
  until it is decided.
- **`rows(of:)` called once per verse group, and an opening on the first
  row only.** Called a group at a time, a section at verse 1 over a
  sub-heading at verse 3 was a stray trail, and a section already drawn
  was named again in a later group. An opening keyed by module and given
  only to the first row named one of two sections carried over, and none
  where the first row was an introduction; the phone found that on 97
  ESVSB chapters (0082). The rows are made once over the whole list, and
  every row opens with what it starts inside.
- **Display order** (book, verse, `order_index`, id), which core had
  proposed for the Mac (0082), as `inDisplayOrder`. The owner chose printed
  order for both panels, so it was never built.
- A `has_children` column (a format change and a phone migration for one
  indexed lookup); ancestors added to the page (they would be drawn); an
  `id` field on the annotation model (the builder would then take what the
  schema refuses).

## Consequences

- Both apps draw a 2.3 unit's blocks, notes and label from the page they
  already read, and open a link where core says. Each app's own fold, label
  and column choice goes, in its own commits (0082 for the Mac's pane).
  Found in review and left to the Mac: it fingerprints `hasBlocks` on the
  UI actor, and should fingerprint `blocksJSON`; and a figure stored with
  only its content draws nothing there until the Mac adds the phone's
  fallback.
- `readCommentary` serves prose only, since a 2.2 verse's notes may be its
  chapter's.
- Recorded edges:
  - **Five English-only verses, awaiting the owner.** Nehemiah 7:68,
    Psalm 13:6, Isaiah 64:1, Acts 19:41 and 2 Corinthians 13:14 have no
    counterpart in Lamp's data for the other schemes, so under the rule
    they open nothing in a translation numbered otherwise. Psalm 13:6 opened the Septuagint's 12:6
    before, by accident of the old mapping. The fix is three or four
    Lamp-owned versification lines, such as `PSA 13:6 = PSA 13:6` and
    `ISA 64:1 = ISA 63:19`: a data change for the owner to approve.
  - **Imported archives.** An imported commentary archive is checked for
    its column names only, so a reader can meet a UTF-16 file, `NOCASE`
    ids, a BLOB id beside TEXT ids, or a NULL book. The readers and the
    resolver handle each: a column that is not UTF-8 text reads as none,
    the resolver compares every id `COLLATE BINARY`, and it passes over a
    row with a NUL in its id or no book. Three cases are left. A BLOB id
    and a TEXT id of the same bytes are one id when read as text. GRDB
    truncates a stored row id at a NUL when it decodes it. A front-matter
    table without a key may hold one section twice: only the copy its link
    opens is a hit, but the other, ranked first, can take a place in the
    search's limit and then be dropped. An archive with no `parent_id`
    index scans the table once per batch of 500 ids, about 681,000
    instructions for one NIC page; every file core builds has the index, and so does the phone's
    database. Follow-up: the import check (`validateImportSchema`) refuses
    such archives at the door: UTF-8, `BINARY` on id, module, section and
    parent columns, TEXT ids, a book that is never NULL.
  - **The library opens a module by id alone.** `databaseURL(moduleID:)`
    prefers a local file, so a bundled commentary that shares its id with a
    local module of another kind reads the local one. `installedModules()`
    keys modules by `String`, which merges two ids that differ only in
    Unicode form. The library's commentary reads take this from
    `commentaryPages` (found by Codex on 5216ea7). Follow-up: fix both for
    every read at once.
  - **Accent-sensitive fallbacks.** Without a usable index, book search and
    unit search prefilter with the accent-sensitive `sqlLikePredicate`, so a
    prefix such as `*esurr` can miss `résurrection` that the index finds.
    6.6 dropped the prefilter for front matter. The same fix may apply to
    books and units.
  - **Removing a module leaves its media.** `LampLibrary.remove` deletes
    the module and its database only. On a case-insensitive volume a later
    module whose id differs only in case inherits the files, and step 7's
    create-only uploads could make them the server's copies. Follow-up:
    removal deletes the module's media folder for every kind.
  - A 2.2 text whose footnote span gives `id` and `data.footnoteId`
    differently opens `data.footnoteId` here and `id` on an older phone.
  - A book whose id is `Commentaries` stops reading `Media/Commentaries`
    as its own pictures.
  - One overlapping pair of same-kind spans in a long text sends the whole
    text through the full resolve (1 ms to 128 ms for a synthetic 4,000
    spans). No bundled text has one.

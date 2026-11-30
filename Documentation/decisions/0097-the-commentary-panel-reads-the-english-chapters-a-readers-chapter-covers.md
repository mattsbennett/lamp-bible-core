# 0097. The commentary panel reads the English chapters a reader's chapter covers, and stands apart at a link

Status: Accepted, 2026-11-30. Two decisions. The owner's, that the panel
may stand apart from the reader's chapter when it lands from a link: built
on the phone (iOS 2deb3ac..61197b6); the Mac's comes with M4. The
coordinator refined when it is away the same day, to a note outside the
chapters the panel shows. Core's, the
mapping the panel reads by while a reader reads on: core 859657d
(`LampVersification.englishChapters(covering:of:in:)`), held by
`LampVersificationEnglishChaptersTests`; and, corrected the same day, the
verse a row moves the reader to: core 2a3bcc6
(`LampVersification.readerVerse(forEnglish:through:in:loaded:)`), held by
`LampVersificationReaderVerseTests`, in place of `readerOpens`, after the
phone's Codex found three cases it moves the reader wrongly. Neither app
reads by them yet. Follows 0074, whose rule for opening a passage
(`readerOpens`) it is built on, and which still opens a link.

## Context

A commentary keys its units to Lamp's English numbering: a unit's `sv`,
`ev` and `chapter` are English, as every passage Lamp names is (0074). Both
apps' panels asked core for the page of the reader's own chapter number.
A reader in another numbering got another chapter's notes. Brenton's
Psalm 50, the Septuagint's, is the English Psalm 51; the panel showed the
English Psalm 50's notes, which are on a different psalm. The same holds
for most of the Psalter in a Septuagint or Vulgate text, and for the end
of Malachi and Joel in a Hebrew-numbered one: the original's Malachi 3
runs to verse 24, and its 3:19–24 is the English 4:1–6.

A link had the opposite trouble. A note opened from a link is in the
note's own chapter, which need not be the reader's: its numbering may
differ from the reader's, or the note may be filed under no chapter at all
(0074's page of no chapter). The owner settled that case first, on
2026-11-30, for both apps.

## Decision

- **The panel may stand apart from the reader's chapter at a link**
  (owner, 2026-11-30). When the panel lands on a note from a link whose
  numbering differs from the reader's, or a note that has no chapter, it
  opens the note's own chapter, or the page of no chapter. It marks that
  it is away from the reader, and offers a way back to the reader's
  chapter. Verse sync is off while it is away: the reader's verse is in
  another chapter, or the page has none to follow. Ordinary reading is
  unchanged by this: the panel follows the reader's chapter, now by the
  mapping below. The phone built it (iOS 2deb3ac..61197b6). The Mac's comes
  with M4, its links, which already planned to use the note's own chapter.
- **Away means the note is not among the chapters the panel shows**
  (the coordinator's refinement of 2026-11-30). The panel shows
  `englishChapters(covering:of:in:)` of the reader's chapter, or the
  reader's own chapter where its numbering is the same as English. A link
  landing on a note in one of those chapters is at home: the panel shows
  no capsule, and verse sync stays on. It is away only when the note's
  chapter is outside them, or the note has none. This refines the owner's
  rule rather than reversing it: the owner's aim was that the note is
  shown, and a note on a chapter the panel already shows is shown there.
  A link "whose numbering differs from the reader's" was the owner's sign
  that the note might be elsewhere; the chapters shown are the test.
- **While a reader reads on, the panel asks for the English chapters its
  chapter covers**, not for its chapter number.
  `LampVersification.englishChapters(covering:of:in:)` takes the reader's
  chapter in the reading translation's own `LampVersification` and returns
  the English chapters that hold any of its verses, in English reading
  order:
  - Each verse the source has maps as a reader opening it would
    (`readerOpens`): all of its counterparts in English
    (`counterparts(of:in:)`), not only the first, since a chapter holds a
    note on any verse of it. A verse 0 the source titles is a verse like
    any other: the Septuagint's Psalm 147:0 is the English 147:12.
  - English, or a numbering the same as English however its lines were
    given, is the chapter itself, read without mapping a verse. It is the
    same test `counterparts` makes (the scheme, and the numbering left by
    its lines).
  - A chapter the source lacks is none. So is one no English chapter
    holds: the Septuagint's Psalm 151 is the book `PS2` in every scheme,
    and English has no such psalm.

  The Septuagint's Psalm 50 is the English [51]; its Psalm 9 is [9, 10]
  and its 113 is [114, 115]; the original's Malachi 3 is [3, 4], and its
  Joel 3 is [2].
- **The answer is a list of `LampVersification.Chapter`, a book and a
  chapter.** A chapter's verses can cross into another book: the
  Septuagint numbers Nehemiah as Ezra 11–23, so its Ezra 13 is the English
  Nehemiah 3 and 4. A chapter number alone would lose that, a `BBCCC000`
  reference reads as a psalm's title verse, and `book × 1000 + chapter`
  would be a third integer form beside the BBCCCVVV reference and the
  page's separate book and chapter. A pair is what
  `LampCommentaryReader.page(in:module:bookNumber:chapterNumber:…)` takes.
- **Verse sync, the reader's verse to the panel's, needs no new API:**
  `source.counterparts(of: verse, in: .standard(.english))`, all of them,
  as a title can be two. Both apps already call it.
- **Verse sync, a row to the reader's verse, is
  `LampVersification.readerVerse(forEnglish:through:in:loaded:)`**
  (corrected 2026-11-30; core 2a3bcc6, held by
  `LampVersificationReaderVerseTests`). It takes the row's English start
  and end, the reader's numbering, and `loaded`, which says whether the
  reader has a verse loaded. It walks the row's English verses in order
  (`verses(from:through:)`, so an omitted verse is skipped), takes every
  counterpart of each in the reader's numbering, in its reading order,
  and returns the first `loaded` accepts; nil where none is, and the
  reader stays where it is. A verse-0 counterpart counts only where the
  reader keeps that row, which `loaded` says: the English Psalm 147:12 is
  the Septuagint's 147:0 and 147:1, and lands on 147:1 in a reader that
  keeps the title as a heading; where the title's only counterpart is a
  verse 0 the reader keeps as a heading, the row lands on that chapter's
  verse 1, as `readerOpens` opens it; `holds`, as in `readerOpens`, says
  whether the translation keeps a verse-0 row at all, so a title a
  reading left out is not taken for a heading (the phone's Codex). A row on a chapter's head (a verse
  0 English does not title, where an introduction is filed) is read from
  the chapter's verse 1. An end in another book than the start is the
  start alone, and the walk covers only the books a scheme holds, so a
  malformed `ev` cannot run it on (the phone's Codex and Codex). English,
  or a numbering the same as English, is the first of the row's verses
  `loaded` accepts.

  This record first sent a row to the reader by `readerOpens` on the
  row's start. The phone's Codex found three cases where that moves the
  reader wrongly or not at all:
  - The English Isaiah 63:19 is the Russian 63:19 **and** 64:1.
    `readerOpens` opens 63:19, though a reader on the Russian Isaiah 64,
    whose panel shows the English 63 and 64, has loaded only 64:1.
  - A reading plan loads the WEB's Romans 14:1–23. The WEB, like the
    Russian Orthodox scheme, numbers the English 16:25–27 as 14:24–26, so
    the panel shows the English Romans 16, and a row on 16:25 opens 14:24,
    which isn't loaded. The reader should not move.
  - A ranged note, the English Joel 2:18–32 beside Brenton's Joel 3
    (the English 2:28–32), starts outside the reader's chapter, and
    `readerOpens` opens 2:18 there.

  `readerOpens` stays what opens a link: a tap outside the panel's sync,
  which may take the reader anywhere, and keeps a title as a heading over
  verse 1. Sync stays among the verses the reader has loaded.
- **How the panel reads two chapters** (for the apps): a page per chapter
  in the order given, earlier passages (`includingEarlierPassages`) asked
  for every chapter, a unit read twice (by its id, compared by bytes)
  drawn once, and
  `LampCommentaryOutline.rows(of:)` made once over the joined list, as
  0074 makes rows once over the whole list.

  Asked for every chapter, not only the first: the chapters covered need
  not run on. Russian and Orthodox Romans 14 covers English Romans 14 and
  16, and a note filed under 15 running into 16 would otherwise be on
  neither page. Found by Codex.

Rejected:

- **Mapping in each app.** Both apps would carry the same walk over a
  chapter's verses. 0074 is the history of what that costs: three copies
  of one rule came to mean three things, and `readerOpens` went into core
  for the same reason.
- **Showing the page by raw chapter number**, as both apps did. It is
  right only where the reader is English-numbered, and wrong without any
  sign of it elsewhere: a whole other psalm's notes, or half of Malachi 4
  missing beside Malachi 3.
- **The first counterpart only** (`opens(_:in:)`). It is for going
  somewhere; a chapter holds a note on any verse, so it wants every
  counterpart, as counting and crossing do.
- **An integer chapter reference**, `BBCCC000` or `book × 1000 + chapter`
  (above).
- **`readerOpens` on a row's start for sync**, as this record first said
  (the three cases above). It answers where a passage opens, not which
  loaded verse a row is.
- **A map of every reader verse a row is**, a `readerVerses(forEnglish:in:)` never built.
  `counterparts` already gives that; what the panel lacked was a choice
  among the verses the reader has loaded, which `readerVerse` makes.

## Consequences

- Neither panel reads by the API yet; each takes it in its own commits.
  Until then a Septuagint or Hebrew-numbered reader still sees the notes
  of its chapter number.
- A link landing and reading on now use one mapping: the note's own
  chapter is an English one, and reading on asks for English ones.
- Recorded edges:
  - **A covering chapter is read whole.** The original's Joel 3 is only
    the English 2:28–32, but the panel shows all of the English Joel 2,
    most of it on the reader's previous chapter. Verse sync lands on the
    right note; the rest is above it. Trimming a page to the verses the
    reader's chapter covers would need a page read by a range, which
    `page` does not have (it takes one `reference`).
  - **Order is English order**, not the reader's. The two agree for every
    chapter tested, but a chapter whose verses run against English order
    would list its chapters in English order.
  - The five English-only verses of 0074 (Psalm 13:6 among them) are in no
    reader chapter of another numbering. Their chapters still come in by
    their other verses, so their notes are shown.
- Follow-ups:
  - **The phone**: read by `englishChapters(covering:of:in:)` while
    reading on, and record the sha of the stand-apart work here.
  - **The Mac**: the same in M2's pane, and the owner's stand-apart rule,
    as refined above, with M4's links.
  - **Both apps**: test "away" against the chapters shown, not the link's
    numbering, so a landing on a covering chapter keeps verse sync on.
  - **Both apps**: move the reader from a row by `readerVerse`, with the
    verses the reader has loaded, not by `readerOpens`.

# 0118. The Mac reader draws a translation's lines, markers, headings and notes

Status: Accepted, 2026-12-01. Mac 263e95da..06b6e9c5 on main (on bbc4d836). The Mac's half of core
0090's translation stack, the last rich-modules item on the Mac. Mac
branch `translation-drawing` on Mac origin/main bbc4d836, core
origin/main at the time (after 0117); core unchanged. Commits:
263e95da (item 1), b98ad2e3 (item 2), 1ea699a5 (Codex round 1 on item 1),
538533f3 (item 6), 582c635b (item 3), 1fbfd3c9 (item 4), 2770b86e
(item 5), da6b4356 and 06b6e9c5 (Codex rounds 2 and 3, below). Number: 0116 and 0117 are taken; the next free is 0118 or later,
to confirm when it lands. Amends record 0098's run-boundary clause;
extends record 0107 to both marker kinds and to verses drawn in lines.
Plan: Fable's TranslationDrawingPlan, with the owner's decisions of
2026-12-01. Reviewed by Codex in three rounds, the loop closed (Review, below).

## Context

Core's translation stack (0090) carries a verse's poetry lines
(`LampVersePoetry.lines`, laid out by `LampVerseLayout.runs`), its
cross-references (`LampVerseCrossReference`), heading kinds
(`LampHeadingKind`), styled footnotes (`LampVerseFootnote.resolvedContent`)
and a chapter's apparatus in one read (`LampLibrary.chapterApparatus`). The
phone draws all of it. The Mac drew none of it: it read each footnoted
verse's notes with `verseStudyData`, drew a verse's poetry by its whole-verse
indent or a guessed split, every heading by `level` alone, and notes as
plain words.

## Decision

### Item 1. A chapter's apparatus in one read

- The reader reads what a translation prints beside the passage with one
  `chapterApparatus` read a chapter (`ReaderApparatusLoader`, in
  `ReaderSupport.swift`), where it read `verseStudyData` once for each verse
  with `hasFootnotes`. It holds the reading's as a `ReaderHeldApparatus`
  (below) and each companion column's by verse.
- **A verse with only cross-references is read.** It advertises no
  footnotes, so the per-verse read never asked for it.
- **Each chapter is read once,** however many times it is named: a
  companion's chapters are read by the places its verses were fetched from,
  one read each.
- **A chapter that fails to read has none;** the others are kept, as a verse
  that failed to read had none. Cancellation stops the read.
- **A mark naming no note the verse has is neither drawn nor numbered,** as
  on the phone (`ReaderVerseLayout(verse:apparatus:)` gives it no place);
  the others keep their stored indices. The per-verse read dropped a verse whose notes were empty;
  a chapter read keeps the verse, so the rule moved to the numbering.
- **Core's end mark is kept.** A note no mark names is given one at the
  verse's code-point length by core; it is numbered and drawn after the last
  word, and 0098's conversion of an old import's marks leaves it where it is.
- The Verse inspector still reads its one verse with `verseStudyData`, which
  it needs for the verse's tags as well.

### Item 1, Codex round 1

- **The apparatus is drawn only over its own translation.** On an
  uncached translation switch the reader's selected translation changes
  before its chapter does, and a read finishing between the two put the
  new translation's markers on the old text. The read now follows the
  chapters drawn (their `translationID`, in the load task's key and the
  read) and is held with it (`ReaderHeldApparatus`): drawn only over text
  in that translation.
- **The reader's text builder is `ReaderVerseText`,** moved out of the
  view, which the view and the measurement both use.

### Item 2. Poetry lines, with markers on core's runs

- **One text view a verse, broken into its lines** (`ReaderVerseLayout`, in
  `ReaderSupport.swift`), as the phone draws them
  (`TranslationVerseLineLayout`). The layout is core's
  `LampVerseLayout.runs`, given the verse's `poetry` and its footnote marks
  in code points through 0098's `LampVerseOffsetUnits` (not core's
  `apparatus:` overload, which reads stored offsets raw).
- **A break is the joining space drawn as `"\n"`,** one UTF-16 unit for
  one, so the drawn verse is as long as its text and every Character count
  holds: highlights, a click's place, notes and Add Note's offsets read the
  same Characters as the verse unbroken. A line with no space before it
  carries on the line before; a unit that is `"\n"` already, or follows
  `"\r"`, is left. The break is marked `ReaderTextMarks.lineBreak`, and
  `ReaderTextMarks.passage` reads it as the space it was, so Copy as
  Citation and Add Note quote the stored words. It carries no highlight
  ground, so a highlight across it is not painted out to the line's end.
- **Indent is a paragraph style a line,** in place of the view padding:
  22 pt a step, a wrapped line one step deeper (the owner's decision 1, the
  phone's), never past four steps; a flush line (indent 0) wraps flush. A
  stanza starting inside a verse has 16 pt above its line; one starting with
  the verse keeps the row's padding. Every verse of poetry is set this way,
  so a whole-verse poetry verse now wraps a step in where it wrapped flush.
- **The text system gives a paragraph its first character's style,** so
  after the number, a stacked companion's name and the numerals go in,
  `settleParagraphs(in:)` gives each paragraph holding a line's style
  (`ReaderTextMarks.lineStyle`) that style throughout. A paragraph with
  none — prose — is left exactly as it was.
- **Amends 0098's run-boundary clause.** 0098 kept a note at a run's
  boundary in the run after it. Core's rule replaces it: a marker belongs to
  the run that ends at or after it, held inside that run's drawn words, so
  a note at a line's start, or stored after the space that parts two lines,
  is drawn at the end of the line before, ahead of the break. A marker
  inside a Character still goes to its end (0098), and core drops one past
  the text. Footnotes are numbered 1, 2, … in the order drawn
  (`runs.flatMap(\.marks)`); a mark no text holds — an old import's mark
  outside its text — is no longer numbered, where 0098 numbered it last
  (`anOldImportsMarkOutsideTheTextIsLeftOut` now reads 1 and 2, not 2
  and 4). `LampReaderFootnoteMarks.insertions(in:fromCharacter:toCharacter:markedAt:)`
  and `numberingOrder` are gone; the tests that pinned the reader's rule
  (`aNoteInALaterRunIsCountedFromThatRun`,
  `aNoteInsideARunsLastCharacterGoesToTheNextRun`, and
  `ReaderFootnoteMarkTests`' run cases) were rewritten to core's.
- **The guessed split goes through the same layout.** Where a verse has
  no usable lines, a quotation `ReaderPoetryLayout.partialRange` guesses is
  poetry becomes lines: the words before it flush (the verse begins its
  own line), the quotation at the verse's indent (at least 1), the words
  after it, past the space, flush. Lines win wherever a verse has them. The
  three-text-view path is gone. Retire the guess once a bundle with lines
  ships.
- **Extends 0107 to verses with lines:** two notes at a Hebrew line's start
  stand at the end of the line before, 1 right of 2, as one group with one
  shared link.

### Edges recorded (lines)

- **Native Copy keeps the line breaks** (the text view copies what it
  draws); Copy as Citation and Add Note do not.
- **A right-to-left verse with lines:** each line is its own paragraph and
  takes its own direction. Under a stacked companion's Latin name the first
  line runs left to right, the rest right to left. No right-to-left
  translation is known to carry lines.
- Lines are not drawn in scripture previews, popovers or the Verse
  inspector's verse text.

### Item 6. Continuous Paragraph Flow carries a verse's lines on

The owner's decision 2(b), as the phone does it. Done after item 2.

- **The reader's planner** (`ReaderParagraphPlanner.paragraphs(in:carriesOnLines: true)`,
  through `ReaderParagraphAnchorStore`): a verse whose first words come
  before its first line (its first run begins no line: `poetry.indent` 0
  and no stanza break) carries on the paragraph before; a verse whose last
  line is set flush (indent 0) carries on into the prose after it. A
  paragraph marker, a heading or a stanza break still starts a paragraph.
  A verse with no lines of its own that break inside it is a verse of
  poetry or of prose as before (`ReaderVerseLayout.carryOn(of:)`, nil as
  the phone's layout is nil for it). A guessed quotation is not lines of
  its own, and keeps its verse a paragraph.
- **One text view holds the carried paragraph:** the prose before, the
  lead-in on its line, each later line a paragraph with its own style, the
  flush line and the prose after it on one line. `settleParagraphs` sets
  the flush line's paragraph, prose after it included, by the flush line's
  style.
- **Scripture previews keep their grouping** (the planner's default,
  `carriesOnLines: false`): they draw no lines, so carried on they would
  run a poetry verse into prose with no breaks.

### Item 3. Cross-reference markers, the panel, and the setting to hide them

- **Both kinds through one layout.** `ReaderVerseLayout` places footnotes'
  and cross-references' markers by core's runs; at one place footnotes come
  before cross-references, each as stored. A cross-reference's offsets were
  written in code points from the first and are read as they are. Footnotes
  are numbered among themselves, 1, 2, … as drawn; a cross-reference shows
  its printed label, or a dagger (U+2020) with none, raised and in italic in
  the secondary colour, as the phone sets it. A cross-reference with
  neither a passage nor printed words opens nothing, and is neither drawn
  nor counted, as a footnote mark naming no note is.
- **Extends 0107 to both kinds.** Markers at one place are one group,
  whatever their kinds: a figure space after each marker another follows,
  one shared `.link` (the first drawn, `groupLeads` by drawn order), each
  marker's own note in `ReaderTextMarks.noteLink`. The separator and the
  group are worked out after the hide setting is applied.
- **A marker's link names its kind** (`ReaderNoteLink`): a footnote's
  `lamp-bible-footnote://<verse>/<stored index>`, a cross-reference's
  `lamp-bible-cross-reference://…`, each with `?in=<companion>`. The index
  is the stored one, where it was the numbering position.
  `TranslationReaderView.handleReaderLink` reads both.
- **The panel under the verse opens both** (the owner's decision 3,
  `ReaderOpenedNote`): a note's number and words; a cross-reference's label,
  its printed words, then a row for each passage, which opens
  `ScriptureReferencePopover` in the passage's translation, unmapped. A
  second click on a marker closes it.
- **A companion's cross-reference** is drawn and previewed in the
  companion's translation, with no Open buttons (decision 7): opened in
  the reading's translation it would name other verses.
- **The setting:** Appearance ▸ Cross-Reference Markers, beside Layout,
  `reader.showsCrossReferenceMarkers`, default on (the phone's key and
  default). It hides only cross-references' markers, before anything is
  placed, so a verse is drawn exactly as one with only its footnotes, and
  closes an open cross-reference. The Appearance menu's legend now reads
  "Blue number in the text — translator's note" and "Grey letter or † in
  the text — cross-reference"; it said "Blue letter", stale since 0098.

### Edges recorded (markers)

- **A Latin letter in a Hebrew verse** (the plan's open question): laid
  out by TextKit 1, a footnote and the letter a at a Hebrew verse's end
  draw 1 then a, right to left, both beside the last word; a footnote and
  a dagger read 1 then †. But under a stacked companion's Latin name (a
  left-to-right paragraph) the letter does not stay beside the last word:
  it draws more than 40 pt away, as the plan predicted. **Recorded, not
  fixed** (the owner, 2026-12-01): it needs a right-to-left translation
  with lettered cross-references read under a stacked Latin companion,
  and none is known; the figure space orders numerals and neutrals, not a
  strong left-to-right letter, and isolates were rejected for the Mac
  (0107). `aLetterLabelInAHebrewVerseUnderALatinName` holds it as a known
  issue, so it flips if the drawing changes.
- **A numeral label** on a cross-reference looks like a footnote's,
  told apart only by its italic and colour.
- VoiceOver is not given anything new for the markers.

### Item 4. Styled notes

- **A note is drawn in its styles** (`ReaderFootnoteStyling`, `ReaderFootnoteText`):
  `LampVerseFootnote.resolvedContent`, styled by the book reader's
  `BookReaderTextStyling` as a translation's (`containingKind`
  "translation"), drawn by `BookInlineText`: italic, bold, small capitals,
  its passages and its links. In the panel under the verse and in the
  Verse inspector's list of the verse's notes.
- **A passage in a note previews in the note's own translation,**
  unmapped (`ScriptureReferencePopover` with the apparatus's
  `translationID`); a companion's note's previews have no Open buttons, as
  its cross-references' have none.
- **A link opens its place through the window's reader**
  (`referenceActions.openPlace`). It is drawn plain until the panel has read
  whether its place can be opened, and for good where it cannot: a book
  link whose book is not installed or no longer has the section, read as a
  commentary's link to a book is (`CommentaryBookLink.opens`), or a
  commentary link `LampLibrary.resolveCommentaryLink` finds no place for,
  as the phone draws a link to a module not installed.
- The Verse inspector still reads its one verse with `verseStudyData`, by
  the selected translation; its notes' passages preview in the chapter's.

### Item 5. Heading kinds

- **A heading is set by its kind** (`ReaderHeadingStyle`), as the phone
  sets it, and **every kind in the grey of the book's name** over each
  chapter (`lampVerseNumber`; the owner's decision 5), sections included,
  which were the label colour:
  - section: by `level`, as the Mac set every heading (the first bold and
    a touch larger than the text, the second semibold and a touch smaller);
  - division: larger, centred, small capitals, more room above and below;
  - superscription: italic at the text's size;
  - acrostic: small capitals, semibold;
  - speaker: small capitals, a little smaller;
  - note: small.
  A title, a speaker and a note sit closer to their verse (12 pt above,
  where a section has 28 or 34). A kind this build does not know is a
  section (core's `LampHeadingKind`). Headings before one verse keep the
  chapter's order.
- The reader's headings stay in the system face, as they were; the
  phone's are in its body face.

### Codex round 2, on the whole branch

- **A passage outside the plan reading on screen** (P2): a note's or a
  cross-reference's preview offered Open in Current View and Open in New
  Tab, which moved the tab while the window's plan reading stayed on
  screen. The panel's previews now go through
  `ReaderReferenceActions.leavingPlan`, which leaves plan mode first for a
  passage in no reading, by the one plan rule M4's commentary links follow
  (`CommentaryReaderMove.opening(_:planReadings:)`, which `readerMove` now
  calls; `PlanReadingMode.readingRanges` gives the window and the reader
  the same ranges).
- **A translation replaced under its id** (P2): the apparatus read and
  the held apparatus are keyed by the translation's file revision as well
  (`LibraryModel.translationRevisions`, `ReaderHeldApparatus.key`), so a
  reinstall reads again, and what was read from the old edition is not
  drawn over the new one's text.
- **Two notes with one id** (P2): a note's link check is keyed by its
  verse, kind, stored index and companion (`ReaderFootnoteText.lookupID`),
  and the panel's note view takes that identity, so moving from one
  verse's note to another's with the same id checks the second's links.
- **A stanza on a verse's first line** (P3): one set on a line at offset 0
  and not on the verse is the verse's first run's (core's), and the row's
  and the paragraph's room above it read it (`ReaderVerseLayout.beginsStanza`,
  `ReaderTextInset.rowTop`/`paragraphTop`); so does the carry-on planner.
- **The separator a break stands for** (P3): `ReaderTextMarks.lineBreak`
  holds the separator stored — a space, a no-break space, a tab — and
  `passage(in:range:)` reads it back, so a quotation is the stored words.

### Codex round 3, confirming

- **A verse's markers come from its own edition** (P2): the held
  apparatus keeps the text of each verse it was read beside, from the same
  read, and is drawn only over a verse whose text is that text
  (`ReaderHeldApparatus.texts`). A plan reading's request carries the
  translation's revision too (`PlanReadingChapterRequest.revision`), so a
  replaced translation's reading is read again, as the chapter is.
- **The study pane's previews leave a plan reading too** (P2): the window
  gives the study pane its actions through the plan
  (`ReaderReferenceActions.leavingPlan(_:leavePlan:)`, from
  `windowReferenceActions`), as the reader's note panel has them, so a
  Verse inspector note's passage outside the plan, and any passage the
  pane opens there, is shown.
- **A note's book link is checked by its section** (P2), as above.
- **A selection keeps its words** (P2): when a reader text is set again
  under a selection, as Cross-Reference Markers shown or hidden do,
  `ReaderHighlightMarks.remapped` carries it onto the same words by their
  verse offsets, checked by the words and the passage they read; where
  that is not sound the selection is dropped, never put on other words.
- **A guessed quotation touching its lead-in** (P3), as in `said:“…`,
  keeps its line at the verse's indent, on a break of the reader's own put
  in (`Line.insertsBreak`) and marked as apparatus, so no count into the
  verse and no quotation includes it.

## Measurements

Taken on this Mac under the build lock, by
`TranslationReaderMeasurementTests` (`LAMP_SCALE=1`, debug build): a
made-up 176-verse chapter with a note on every verse, as `prose` and as
`lines` (each verse two lines, the second at indent 2, its note at the
second line's start). No compiler running; load averages from other
sessions are given with each set.

- **Reading the apparatus** (5 runs in one process, load 2.2-4.6): 176
  `verseStudyData` reads 26.3-32.7 ms; one `chapterApparatus` 1.7-2.3 ms.
- **Building and first laying out the chapter's rows at 760 pt,** through
  the reader's own text builder (`ReaderVerseText`). Before: 7a01a30c's
  view code, copied unchanged into a throwaway test struct (not committed,
  since removed). After: 2770b86e. Interleaved: six rounds, each fixture
  run before and after in alternating order, one layout a process (in one
  process each later layout ran ~35 ms slower than the one before,
  whatever the height cache). Load 2.5-3.1.

  | | build (ms) | first layout (ms) |
  |---|---|---|
  | prose before | 32.2-35.7 | 67.5-69.3 (mean 68.5) |
  | prose after | 32.7-35.5 | 67.7-69.8 (mean 68.6) |
  | lines before | 31.5-36.3 | 67.9-69.9 (mean 69.0) |
  | lines after | 34.8-38.3 | 74.4-77.2 (mean 75.9) |

  Drawing lines costs about 3-4 ms to build (core's layout per verse) and
  7 ms to lay out (a paragraph style a line) for 176 verses, about 10%.
  **Prose is unchanged.** Earlier blocked runs, before then after, showed
  prose 6-9 ms slower after; interleaved, the difference is gone, and a
  prose row's drawn text, its runs and their attributes are the same
  before and after (dumped and compared; only the dynamic colours'
  per-process identities differ). It was the order of the runs under
  changing load, not the branch.
- Earlier figures (the harness's own copy of the text code, and two blocked
  passes) are superseded by these.

## Review

Three Codex rounds, the loop closed after the third:

1. On item 1: one P2 (a translation switch's read) and one P3 (the
   measurement's own copy of the text code), fixed in 1ea699a5.
2. On the whole branch: three P2s and two P3s, fixed in da6b4356.
3. Confirming, on the whole branch: four P2s and one P3, fixed in
   06b6e9c5. The loop closes here: no fourth round.

## Held by

- `TranslationApparatusLoadTests`: a verse with only cross-references is
  loaded; core's end mark is kept and drawn at the verse's end; a mark naming
  no note is not numbered; each chapter is read once; a failed chapter read
  leaves the others. Each bit when its rule was broken. They run the loader
  and the numbering; the reader's `.task` that calls the loader is not run.
- `TranslationVerseLinesTests`, `VerseCodePointOffsetTests`,
  `ReaderFootnoteMarkTests` (FootnoteFieldTests.swift),
  `RightToLeftFootnoteMarkTests`: the lines, their breaks, indents, wraps
  and stanza gaps by TextKit 1 glyph origins, highlights, positions and
  passages across a break, the guess through the layout, core's
  run-boundary rule, 0107 on a Hebrew verse in lines.
- `TranslationParagraphFlowTests`: the carry-on, the reader's store, the
  previews' grouping kept, a prose paragraph unchanged.
- `TranslationCrossReferenceMarkerTests`: both kinds at one place, the
  dagger, hidden equals footnote-only, an entry naming nothing, what each
  marker opens, links and the hit tester, the right-to-left cases (one a
  known issue, above).
- `TranslationNoteStylingTests`: each style's role, a link not opening
  drawn plain, a companion's passage previewed in its translation.
- `TranslationHeadingKindTests`: each kind's style, an unknown kind, order.
- Every one of these was mutated, seen to fail, and restored. They run
  seams — the loader, `ReaderVerseLayout`, `ReaderVerseText`, the planner,
  `ReaderOpenedNote`, `ReaderNoteLink`, the styling and heading functions;
  the SwiftUI rows, panel, popovers, the Appearance toggle and the
  reader's `.task` are not run.
- `TranslationDrawingReviewTests` and `TranslationDrawingConfirmingRoundTests`:
  Codex rounds 2 and 3, each bitten.
- The whole Mac `swift test` (stdin closed) at 06b6e9c5: 2535 tests in 281
  suites, the one known issue, and one failure outside this work —
  `LampVideoPreparationTests.aSeeThroughVideoGetsNoRange`, AVFoundation
  -11800 / -12815 on a see-through encode, the sporadic failure on record —
  which passed with its suite run alone (36 tests); and 100 in 16
  (LampMCPServerTests).

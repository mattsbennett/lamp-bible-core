# 0107. The Mac reader keeps right-to-left footnote markers in order by a figure space

Status: Accepted, 2026-11-30. Mac 78eb333d on main (on e39ed31a), core
375c6a0. Number 0107: 0104–0106 are held by the deck session's unpushed
records. Closes record 0098's second
edge, and amends 0098's numbering clause: notes at one place are set apart
by a character, a figure space, where 0098 said "not by a character". The
owner accepted on 2026-11-30 that a copy of two notes then reads "1 2"
where it read "12". Parity with iOS 633126a in what the reader sees.
Plan: Fable's figure-space plan, amended for links (below). Held by
`RightToLeftFootnoteMarkTests` and `VerseCodePointOffsetTests`.

## Context

Notes at one place in a right-to-left verse (the bundled TAHOT, 1 Samuel
9:1) laid out as one left-to-right run of digits, so 2 stood right of 1 and
was read first (0098's second edge). The phone fixed it in 633126a with a
kern and bidi isolates. The Mac tried isolates first (below, Rejected):
three Codex rounds each found another place the generated controls leaked
or resolved in the wrong paragraph.

## Decision

- **A figure space between numerals at one place.** Where another numeral
  follows at its place, a numeral is followed by U+2007 FIGURE SPACE
  (`LampReaderFootnoteMarks.separator`, added by
  `label(_:attributes:gap:)`), in place of the kern. To the bidi
  algorithm it is whitespace, so each numeral is a number of its own,
  ordered by the words around it as the layout engine orders any words:
  right to left after Hebrew, left to right after English or after a
  Latin word in a Hebrew verse, wherever the verse stands in its paragraph
  (a stacked companion's Latin name before it, Continuous Paragraph Flow
  with Latin verses around it, a Latin verse ending in a line break). It
  is not a line-break opportunity, so the numerals never part at a line's
  end. The reader adds no direction mark, isolate or embedding and decides
  no direction; nothing in storage needs filtering on the way out.
- **Its width** is 0.35 × the numeral's size, as the kern was: the space
  takes the numeral's face at the size whose figure space measures that
  advance, found by measuring (the system face's advance does not scale
  linearly with its size, so one proportional resize missed by 0.24 pt at
  12 pt). An English verse draws where the kerned one drew, every glyph
  within half a point.
- **It is the numeral's.** The space takes the numeral's attributes, its
  link and the reader's `apparatus` mark among them, so a click on it
  opens that note, and the reader's offsets, highlights, selections and
  passages pass over it as over the numeral: a highlight or note made
  across two notes at one place saves the offsets of the same words with
  no notes.
- **One link per group.** CoreText lays out a run with a `.link` value of
  its own apart from its neighbours' bidi: numerals each with their own
  link, in a left-to-right line, came apart from their Hebrew word whatever
  the separator (below). So where two or more notes share a place, their
  numerals and spaces carry one shared `.link`, the group's first note's
  (`LampReaderFootnoteMarks.groupLeads`), and each character names its own
  note's link in `ReaderTextMarks.noteLink`. A lone note keeps its own
  `.link`, with no `noteLink`, as before.
- **One resolver.** What a character opens is read by
  `ReaderTextMarks.link(in:)` (its `noteLink`, else its `.link`) and, for a
  click AppKit reports with its character, `link(clicked:at:in:)`. Every
  reader of the footnote link goes through them:
  - a click in the reader's text view
    (`ReaderTextRepresentable.Coordinator.textView(_:clickedOnLink:at:)`);
  - `ReaderTextLinkHitTester.hit` (its TextKit 1, TextKit 2 and text-field
    paths share `hit(atCharacterIndex:)`), which the pointer's hover and
    the lexical-hover click (`ReaderLexicalHoverStore.linkActivations`)
    read;
  - footnote numerals have no tooltip.
  `TranslationReaderView.handleReaderLink` and `readerFootnoteKey` read
  the URL they are handed, unchanged.

### Edges recorded

- **Activation without a character** (the keyboard's link navigation,
  VoiceOver's press) hands the group's shared link, which opens its first
  note.
- **VoiceOver sees one link for a group**, not one per note, and its
  text reads "1 2".
- **Copies read "1 2"** where they read "12": the space is copied, as the
  numerals always were (accepted by the owner).
- **Copy Link on a later note of a group** (AppKit's context-menu command,
  which reads the shared `.link` and not the resolver) copies the group's
  first note's internal address. Codex's review raised it (P3); it stays,
  since an internal footnote address is seldom copied and the menu item is
  AppKit's. Codex raised the shared VoiceOver link (P2) too; it stays as
  recorded above, the owner being the app's one user.
- **Not verified:** VoiceOver's actual readout, and the reader's serif
  face (the numerals use the system digit face, which was measured).

## Sites

- `LampReaderFootnoteMarks.separator`, `label(_:attributes:gap:)`,
  `separatorFont(like:advance:)`, `groupLeads(_:)`; `ReaderTextMarks.noteLink`,
  `link(in:)`, `link(clicked:at:in:)`; `ReaderTextLinkHitTester`
  (`ReaderSupport.swift`).
- `TranslationReaderView.markingFootnotes`.
- `ReaderTextRepresentable.Coordinator.textView(_:clickedOnLink:at:)`
  (`ReaderTextViews.swift`).

## Tests

`RightToLeftFootnoteMarkTests`, through TextKit 1 glyph origins, with the
reader's attributes (each numeral its note's link, grouped as the reader
groups them, verse numbers with their own links):

- Two notes at one place mid-verse in pointed Hebrew: the verse with
  `1`+U+2007+`2` put in; 1 right of 2, both left of the word before.
- Two and three notes at a Hebrew verse's end: beside the last word, on its
  left, 1 right of 2 right of 3.
- A stacked companion's Latin name, verse number and Hebrew verse: the
  same, and the numerals left of the verse's first letter.
- Latin, Hebrew, Latin verses in one paragraph, and a Latin verse ending
  in a line break before a Hebrew one: the same.
- Two notes after a Latin word in a Hebrew verse: 1 left of 2, right of
  the word.
- An English verse: 1 left of 2, and every glyph within 0.5 pt of the
  kerned version.
- 10 and 11 in a Hebrew verse: each numeral's digits left to right, 10
  right of 11; a space after 1 to 8 at one place, none after 9.
- Storage: no U+2066–2069, U+200E/F, U+202A–E or U+FFFC, no `.kern`; the
  space carries `apparatus`, the group's link and its numeral's own; it
  measures 0.35 × the size within 0.05 pt; a lone note keeps its own link.
- Offsets (core-56): a selection across two notes at one place gives the
  `ReaderHighlightMarks.spans`, `position` and `ReaderTextMarks.passage`
  of the same words with no notes.
- Hit test: in a TextKit 1 `NSTextView`, `ReaderTextLinkHitTester.hit` on
  each of three numerals' glyphs gives that note's link; the click
  resolver, handed the group's shared link and the character, gives it
  too; with no character, the first note.
- Line break: a width sweep never parts the two numerals once the word
  and its numerals fit a line.

`VerseCodePointOffsetTests`: `numeralsAtOnePlaceAreSetApartByAFigureSpace`
and `aTwoDigitNumeralIsSpacedAfterItsLastDigit` replace the two kern tests.

Every layout test but the line break was red on main (its kern). Bites:
per-note links on a group (stacked and mixed paragraphs red); the resolver
ignoring `noteLink` (hit test red); the space without `apparatus` (offsets
red); U+00A0 and U+202F as the separator (every order test red); U+2009
(the numerals parted at widths 149–162); a gap 1.5 × too wide (the English
verse's glyphs moved).

## Rejected

- **Bidi isolates around the numerals, the phone's way (three Codex
  rounds on the Mac).** Round 1: a stacked companion's Latin name made a
  Hebrew verse's paragraph left to right and the isolated numerals jumped
  right of the whole verse; native Copy carried the isolates into plain
  text and RTF. Round 2: Copy asks for the legacy pasteboard types the
  filter missed; Add Note's quotation kept the isolates and could cut one
  in half; Continuous Paragraph Flow put a Hebrew verse after a Latin one
  in one left-to-right paragraph; the name's separator sat inside its
  isolate. Round 3: Share, Look Up and Translate take the selection
  without asking the overridden `attributedSubstring`; deleting the
  closing PDI from a rich-text copy took the kern on it, so RTF read "12";
  the filtered accessibility selection no longer matched its range; and a
  Latin verse ending in a line break decided the direction of the
  paragraph after it. Each fix added a control, a filter or a direction
  rule; the figure space needs none.
- **Per-note links within a group.** CoreText lays out a run with a link
  value of its own apart from its neighbours' bidi. Probed with CoreText
  directly (`CTLineCreateWithAttributedString`, no AppKit): pointed Hebrew
  then `1`, U+2007, `2` in 12 pt numerals — with no prefix, right in every
  case; after "BSB 7 " with no links, 1 at x 81 and 2 at x 65 (right);
  with `x://0` on 1 and its space and `x://1` on 2, 1 at x 65 and 2 at
  x 135 (2 right of the whole verse), in the same face at 20 pt, the
  system face at 12 pt and the bold monospaced digits at 12 pt alike; the
  same in TextKit 1 and TextKit 2, and with U+0020 or U+2009 as the
  separator. A custom attribute with differing values, or one link
  shared by the group, keeps the order.
- **Reversed storage order** (2 before 1 in the text). Gets the order
  right only by getting the logical order wrong: Copy, VoiceOver and a
  quotation read 2 before 1. Never built.
- **Superscript digits** (U+00B9, U+00B2). One probe with them ordered
  correctly even with per-note links; unexplained, and it would change the
  drawn glyphs and the copied text.
- **Judging the letters before a note, or the paragraph's direction, in
  the reader.** Two rules for one case, with a paragraph's direction known
  only once assembled; the layout engine orders the numerals itself.
- **Keeping the kern.** In a Hebrew verse the kerned digits are one
  number, 2 right of 1.
- **A no-break space (U+00A0) or narrow no-break space (U+202F).** Common
  separators to the bidi algorithm, which join the numbers again.
- **A thin space (U+2009) or a plain space.** Order right, but a line can
  break between the numerals.

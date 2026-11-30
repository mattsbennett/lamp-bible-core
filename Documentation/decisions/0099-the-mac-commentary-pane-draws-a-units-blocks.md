# 0099. The Mac commentary pane draws a 2.3 unit's blocks: prose as its text, figures, tables and pictures as the book reader's views

Status: Accepted, 2026-11-30, pending only the owner's check of a real wheel
and flick in the installed app. Mac 7335a33b..e302f63a on main (on f6d6d86b), core 8ccd714. Builds on 0082 and 0087, and on 0085 for how a figure is read. Held by
`CommentaryAttachmentGateTests`, `CommentaryBlockReuseTests`,
`CommentaryBlockTextTests`, `CommentaryBlockAttachmentTests` and
`CommentaryNoteTests`. Measured by `CommentaryPaneMeasurementTests`.
Reviewed by Codex in five rounds (below).

## Context

The commentary pane is one TextKit 2 `NSTextView` for the whole chapter
(0082). Until now it drew every unit from its text columns. For a 2.3 unit
that meant drawing the copy of its blocks stored for older readers, core's
projection, so tables, pictures and figures showed as lines of words.

ESVSB is the only real 2.3 commentary. All of it is blocks:

- 16,930 units, with 17,829 paragraphs and 1,546 headings;
- 337 figures and 1 bare table; inside the figures, 162 tables and 224
  pictures;
- at most five rich blocks in a chapter; the largest table is 16 rows by 11
  columns; 29 tables are wider than four columns; 47 cells span rows;
- no notes, recordings, legends, media annotations or figures without parts
  (those are covered by fixtures only).

The book reader (M1) already draws all of these as SwiftUI views
(`BookContentBlockView`).

`NSTextTable` was not an option: using it switches an `NSTextView` to
TextKit 1 for good. A SwiftUI stack of rows was ruled out too: the pane was
one, and 0082 replaced it because NIC's 90,000-character groups made every
linked jump rebuild one on the main thread.

## Decision

- **One text view, still TextKit 2.** Prose blocks are the pane's text. Each
  figure, table, picture and recording is one paragraph holding a single
  attachment character (U+FFFC). The attachment's view provider hosts the
  book reader's SwiftUI view of the block. Before any of this was built, gate
  tests set the conditions it had to meet, and they stay as its guard:
  - the view stays on TextKit 2;
  - the paragraph is as tall as the view at the line's width;
  - later anchors and `place(_:)` are unchanged;
  - clicks land in the block's view;
  - a vertical wheel over a wide table goes up to the pane;
  - VoiceOver reaches the block;
  - scrolling up after a jump below a tall block moves the pane exactly as
    asked.
- **Prose is resolved by core and styled by the pane.** `appendUnit` reads
  `storedParts` once. Paragraphs, headings, quotations, lists, block kinds no
  reader knows, and the content of a figure none of whose parts draws are
  resolved with `LampBookTextResolver.resolve(_:footnoteNumbers:containingKind:
  "commentary")` and styled by an AppKit styler while the chapter is built off
  the main thread:
  - emphasis and small capitals as fonts;
  - citations as the pane's existing preview link;
  - web links at their address;
  - original-language words underlined in their colour;
  - note markers as raised numerals, by the owner's rule.

  A link whose only target is a place is drawn as plain words. A 2.2 unit is
  drawn exactly as before.

  A `crossref` annotation is a citation too, in the pane and in a note's
  popover: core's resolver reads it as one (core 64fcf81), as the pane linked
  cross-references before it drew blocks, through
  `LampCommentaryUnit.scriptureLinks`.
- **The book reader's pieces take a containing kind.**
  - `BookSectionReaderDocument` has an init from decoded blocks, notes,
    note numbers and media, and carries `containingKind` and `mediaFolders`.
  - `BookReaderTextStyling.styled` and `BookTextLink.url` take
    `containingKind`.
  - `BookMediaBlockView` reads the document's folders.
  - A book reads exactly as it did.
- **Each unit drawn by blocks gets its own document.** It holds only the
  unit's blocks drawn by views, the unit's notes numbered by
  `LampCommentaryUnit.footnoteNumbers`, the commentary's media from
  `LampLibrary.commentaryMedia(moduleID:bookNumber:)`, and the folders
  `LampBookMediaFiles.libraryFolders(…, kind: .commentary,
  otherModulesOfKind:)`, which are `Media/Commentaries/<module>`. The media
  list is part of the chapter's fingerprint, waveform samples included.
- **The attachment names its own provider**, by overriding
  `viewProvider(for:location:textContainer:)`. Registering a provider class
  for a file type found nothing: an attachment made without contents keeps
  no file type. It carries a clear 1×1 `image`: with none, TextKit draws a
  document icon under the view, which showed through the view's clear ground
  over a table. Overriding `image(for:attributes:location:textContainer:)`
  instead stops TextKit asking for the view at all.
- **How a block is sized:**
  - It is as wide as the width its line leaves it (the line less its
    paragraph's indent, which TextKit leaves in the width it proposes) and as
    tall as `NSHostingController.sizeThatFits` at that width, measured once
    per width on the main thread inside TextKit's layout.
  - The view is measured `.fixedSize(vertical: true)`. Asked with no height,
    a table's scroll view reported an infinite one.
  - The attachment's foot sits at the font's descender, rounded up as TextKit
    rounds it. Unrounded, a 162 pt figure's line came out 162.38 pt.
  - A picture whose size the module gives holds that room while it loads
    (`BookImageView.reserved`). This also stops the book reader's text
    jumping as pictures arrive.
  - When the view grows or shrinks later (a picture with no size given, once
    read; a recording's transcript opened), it reports its size, width and
    height, through `onGeometryChange`: a pane made wider can leave a grown
    view as tall as it was (a picture held to its greatest height), and the
    paragraph at the new width must still take that height. The provider stores the new height for its own pane,
    keyed weakly by that pane's text layout manager, and lays the paragraph
    out again, which moves what follows. A chapter kept in the cache is
    shown by every pane open on it with the same attachments, so they share
    only the first measurements: one pane's open transcript is not
    another's.
- **One link policy for a commentary** (`CommentaryLink`), for a resolved
  run, wherever it is drawn: a note, its marker or the words it covers,
  opens the note, over anything else on the same words; a citation,
  `scripture` or `crossref`, is previewed by the pane; a web address opens;
  a place target with no web address is plain words. The pane's styler
  reads it, and so does `BookTextLink.url` when `containingKind` is
  "commentary", which hosted blocks' text uses.
- **References the unit did not link are appended**, judged by what the
  drawn unit links (its text from its first character, and the texts its
  blocks' document styles),
  not by whether a reference's words appear: a note over a citation's words
  takes them, and the citation is then added after the unit.
- **Copying across a block copies its words.** `CommentaryTextView`
  writes a selection that spans a block with each block's projection in
  place of its attachment character, as plain and as rich text, and a
  divider as nothing.
- **A hosted block's citations are previewed by the pane.** A passage
  clicked in a table cell or a figure's caption goes to the pane's own
  preview, the one its text's citations use (`BookLinkActions.previewPassage`,
  nil in the book reader, which keeps its text's own popover). That popover,
  `ScriptureReferencePopover`, reads the app's `LibraryModel` from its
  environment, which a block hosted in its own `NSHostingView` does not
  have, so it trapped (Codex). Of every environment value the hosted book
  views read, that was the only one with no default: `bookLinkActions`,
  `bookAnchorBlockIndex`, `font` and `layoutDirection` all have one.
- **One media lookup.** Every place a commentary names a picture or
  recording goes through `BookSectionReaderDocument.media(id:declaredKind:)`
  and `placedMedia(_:)`: native prose, list items and notes in the pane, and
  in hosted blocks a block's own `mediaId`, table cells, captions and figure
  parts. In a commentary the item must be the declared kind (a picture block
  naming a recording, or an annotation declaring `image` over one, draws
  nothing, or the "not a picture" box for a block), and an id counts as
  placed only once it draws. Where a text places media is one reading,
  `BookMediaPlacement.placements(in:)`, core's projection with media
  points: a point at the text's end draws, one past it does not, in prose,
  list items, notes, captions, cells and figure parts alike (a book's prose
  too, where such a point drew before). In a commentary a media block whose
  own item does not draw, missing or of another kind, still draws the
  pictures its caption places under the box. A book's reader ignores the declared kind, as
  before. A duplicate id is its last entry, as the book reader always read
  it, for books and commentaries alike. A note's pictures draw under it in
  the pane and in its popover, so a note of only a picture shows it.
- **A picture a prose text places is drawn under it**, including on a list
  item, set in to the item's level, as the book reader draws it. Each list
  item is its own paragraph. A `media` annotation that declares a kind draws
  only an item of that kind (an image annotation naming a recording draws
  nothing, as the compiler warns). An annotation with no declared kind draws
  either, and a wrong kind named first does not stop the right one named
  later. A commentary's media index is built once per module for the
  chapter and shared by every unit's document.
- **A divider is a paragraph of its own** (`CommentaryRuleAttachment`): a
  hairline in the separator colour with 10 pt above and below. A divider at
  the chapter's end draws, and two together are two.
- **A unit drawn by blocks numbers its notes.** Each note follows the blocks
  as "N⇥words", resolved as the blocks are. Its marker, in the text or in a
  hosted block, opens it in a popover. So do the words a `footnote`
  annotation covers, which are not raised as a marker is. The row's notes as one plain text are
  not drawn as well. An untitled unit whose blocks draw keeps its verse
  label, even when its only block is a picture.
- **VoiceOver reaches the blocks.** `CommentaryTextView.accessibilityChildren`
  adds the views of the attachments laid out in the viewport. The text view
  lists none of its own: its accessibility text carries no attachment
  element, and its accessibility hit test answers the text view itself.

## Consequences

- One drawing of a figure, table, picture or recording serves both readers.
  So do one resolver and one numbering of notes.
- A block is measured the first time TextKit lays it out at a width, on the
  main thread, in one slice that the pane's 4 ms layout-ahead budget cannot
  split. The owner's decision for this cut is to accept that cost. The
  largest real ESVSB table, 16×11, takes about 20 ms, once per width, and only
  when it comes on screen or in the whole-text pass. The 24×40 table in
  fixture (d) is synthetic.
- Resizing the pane measures every block again, once at the new width.
- What the hosted views take to render the first time is not measured. They
  load a run-loop turn after layout, and the harness does not run the run
  loop.
- A test that waits on SwiftUI (a picture loading) must be `async` and await
  between frames. A run loop spun inside a `@MainActor` test never lets work
  finish on the main actor.

### Measurements

Run with `LAMP_SCALE=1 swift test --filter CommentaryPaneMeasurementTests`,
Debug build, on the owner's Mac under `buildlock`, with no `swift-frontend`
running. Mean of five runs, in ms, before → after:

- Before: Mac 7aa03bd5 (rebased as f7c46c52), 07:38, load 2.48.
- After: 795fd4c2, 08:38, load 2.79 then 2.54.

The fixtures are one chapter each:

- (a) 90,000 characters of NIC-shaped 2.2 columns.
- (b) The same words as ESVSB-shaped paragraph blocks.
- (c) (b) plus five figures: two 11-column, 16-row tables with row spans,
  two pictures and a 4-column table.
- (d) (c) plus a 24×40 table.

Before, (c) and (d) drew their figures as projected text.

| Fixture, width | build | viewport | whole text | longest paragraph |
|---|---|---|---|---|
| (a), 410 | 53.1 → 55.0 | 3.9 → 4.0 | 21.2 → 21.7 | 0.3 → 0.3 |
| (a), 760 | 45.7 → 46.4 | 4.2 → 4.3 | 19.0 → 19.1 | 0.3 → 0.2 |
| (b), 410 | 40.1 → 51.8 | 4.3 → 4.4 | 16.0 → 15.9 | 0.2 → 0.2 |
| (b), 760 | 40.9 → 53.9 | 4.9 → 5.2 | 14.4 → 15.0 | 0.2 → 0.2 |
| (c), 410 | 42.4 → 61.1 | 4.0 → 4.4 | 20.8 → 74.0 | 0.2 → 20.4 |
| (c), 760 | 43.9 → 61.1 | 4.8 → 5.0 | 18.6 → 69.4 | 0.3 → 20.2 |
| (d), 410 | 48.8 → 79.7 | 4.0 → 4.3 | 27.6 → 229.6 | 0.3 → 140.3 |
| (d), 760 | 49.4 → 79.6 | 4.6 → 4.9 | 25.7 → 215.7 | 0.2 → 132.2 |

- (a) is unchanged.
- (b) builds about 12 ms slower, off the main thread: the resolver and the
  styler.
- (c) and (d) lay out slower because of the first SwiftUI measure of each
  block. In (d) that is one slice of about 140 ms for the 24×40 table.

### Follow-up

- If a real module ever ships a table far past 16×11, measure tables off the
  main thread ahead of layout, from `LampBookTableLayout`'s sizes and without
  SwiftUI, so the measure is no longer one main-thread slice.
- Not in this cut:
  - opening a book section, or a commentary passage, from a link in the pane;
  - selecting inside a block (a selection across one copies its words);
  - figure titles and captions as the pane's text;
  - numbered notes for NIC's 2.2 columns.
- Probed on real data: ESVSB's Genesis 2, from a copy of the module
  installed in a scratch library, shown in the pane in a window off every
  screen, drawn in light and dark (scratchpad m2b-probe). Both figures draw:
  "The Days of Creation" as a table, and "The Garden of Eden", whose map file
  is not on this Mac, as the missing-file box under its caption. Small
  capitals, bold, italics and citation links draw in the prose around them.
  The probe found the document icon under the view (above).
- Owner-verified after install: a real wheel over a wide table, and a real
  flick back up past a tall block after a jump. A background or off-screen
  copy gets no real scroll events (posted ones never reach its views), so
  the owner checks both in the installed app. The gates check what decides
  both.

### Review

Codex reviewed 297f852d..HEAD in five rounds. Rounds 1–3 found edges of each
feature: block heights that grow, list media, labels, dividers, the
benchmark's cold measure, the waveform hash, set-in width, per-pane heights,
cross-references, note spans, media kinds, the media index, the crash of a
citation's popover in a hosted block, width changes. Round 4 found the two
classes repeating, media kinds and links that differed between the pane's
text and its hosted blocks, and they were fixed as rules: one media lookup
and one link policy (Decision). Round 5 found edges inside those rules: a
link inherited by the break before a unit, caption media under an
unavailable item, a media point past a text's end. All are fixed.

Edges left on record:

- Opening a place from a link in the pane (a book section, a commentary
  passage) is not in this cut: such a link is plain words, or opens its web
  address.
- A book's media block whose item is missing draws only the box, without its
  caption's pictures, as before; a commentary's draws them.
- The first measure of a large table is one main-thread slice (Consequences).

Rejected:

- `NSTextTable` for tables, which switches the view to TextKit 1 for good.
- A SwiftUI stack of units, which 0082 replaced for its main-thread cost.
- Registering the provider for a file type, which found no provider for an
  attachment without contents.
- A fixed room for every picture and transcript state. A picture with no
  size in the module, and a transcript a reader opens, can't be known ahead,
  so the paragraph follows the view instead.

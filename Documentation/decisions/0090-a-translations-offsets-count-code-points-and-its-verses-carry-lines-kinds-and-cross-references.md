# 0090. A translation's offsets count code points, and its verses carry lines, heading kinds and cross-references

Status: Accepted, 2026-11-30. The translation track of
`../RichModulesPlan.md`, in core: beb8168 (1, today's import pinned),
47bc619 (4a, a heading's kind stored and read) and 86ba816 (4b, a verse's
cross-references stored and read), with the phone's v47 (iOS 2d0c6de..b28e63b);
then, landed together on 2026-11-30 as a09b96e..2accb83: 63e804b (2, code
points), 7a4afe2 (3, poetry lines), e76655b (5, kinds given on import),
91c859b (6, cross-references read on import, markers placed in a verse's
runs), 435fa9e (the apparatus decoder for an app without a library),
bfe595e (a footnote no mark names, marked at the verse's end), 5037eac (7,
styled footnotes), 0b4b975 (8, USFM and OSIS note styles) and 2accb83 (this
record, the docs and the example). The apps' halves of commit 2 landed the
same day: the Mac's footnotes by code point (Mac 297f852d..d55e7dac, its
record 0098) and the phone's tags, lines, markers and note sheets (iOS
61197b6..8c5663d and 8c5663d..11b474d). Held by `TranslationCompiledShapeTests` (the pins, each later
commit holding them with its own addition taken out), `LampVerseOffsetsTests`,
`TranslationCodePointOffsetTests`, `LampLibraryTranslationImportTests`,
`TranslationPoetryLinesTests`, `LampVerseLinesTests`,
`LampVerseLinesReaderTests`, `TranslationOlderReaderTests`,
`TranslationHeadingKindTests`, `LampHeadingKindReaderTests`,
`TranslationImportHeadingKindTests`, `TranslationCrossReferenceTests`,
`LampCrossReferenceReaderTests`, `TranslationVerseOlderPhoneTests`,
`TranslationCrossReferenceImportTests`, `LampVerseLayoutMarksTests`,
`LampVerseApparatusLayoutTests`, `LampVerseApparatusDecodingTests`,
`TranslationNoteTextTests`, `LampTranslationNoteReaderTests`,
`LinkTargetSchemaTests`, `TranslationNoteStyleImportTests` and
`SchemaFilesTests` (the made-up `Schemas/translation_example.json`).
Planned by Fable; the owner took four decisions on 2026-11-29 (below);
built by Opus agents a commit at a time, each reviewed by Codex until a
round found only minor edges.

## Context

A translation verse's offsets were counted three ways. Core's importer
(`TranslationCollector`, which the USFM, OSIS and SWORD readers share)
counted Characters, and cut each annotation's `text` from `Array(text)`.
The Python converters, core's readers (`LampLibrary`'s verse annotations,
`LampStrongsAnalyzer`), the shared resolver and the Mac's annotations
counted code points; 155939a measured every bundled tag landing by code
point (TAHOT 54,198, TAGNT 11,252) and none by grapheme. The Mac's footnote
marks and the phone's tags counted Characters. In ASCII the three agree; in
a verse with a combining mark (pointed Hebrew, a decomposed accent) they do
not, and a reader that counts the other way marks the wrong word or drops
it.

The format also lost what the sources say. A `\q` inside a verse broke the
line in the text, but the line itself was lost: the verse kept one indent
for the whole of it, unless no words followed, when it set the next verse's
indent. Headings had a level but no kind, so a section, a speaker, an
acrostic letter and a psalm's title looked alike. Cross-references had no
place: USFM `\x` and OSIS cross-reference notes were dropped. A
translation's footnotes were plain strings, the import flattened every
style inside one, and a study Bible converted for the owner prints notes
with italics and a few links into its own library's front matter.

## Decision

**Code points everywhere.** Annotation `start` and `end`,
`footnote_refs[].offset`, a poetry line's offset, a cross-reference's
offset and a footnote's own spans all count Unicode scalars, as a book's
and a commentary's do. The collector keeps counting Characters inside,
where its text builder needs them, and converts once, last, where a verse
leaves it; a verse whose counts agree is passed through. The import cuts
each tag's `text` by code points. Personal highlights (`sc`/`ec`) are a
different store and stay in Characters.

**A reader never splits a Character.** The collector writes offsets on
Character boundaries, so one inside a Character (between a letter and its
vowel point) can come only from outside data. A reader snaps it: a marker,
an insertion point, forward to the end of the Character holding it; a
range's start back and its end forward, so the range covers every
Character it touches. A poetry line's offset is not snapped: a list with
one inside a Character is no list. `LampVerseOffsets` gives the pieces: a
code-point offset as a `String.Index`, a UTF-16 location and a Character
offset, and back (`characterOffset(ofScalar:)` rounds down,
`isCharacterBoundary(scalar:)` says whether to move, `characterEnd`
snaps a marker).

**Poetry lines.** `verse.poetry.lines: [{ offset, indent, stanzaBreak? }]`,
stored in `poetry_json`, no column. Offsets strictly ascend, each on a
Character boundary; a line starts where its first word lands, so one whose
space the text dropped before closing punctuation carries on the line
before, and a verse's runs joined by single spaces are its text. `indent`
1 and up is a poetry line; `indent: 0` is a line set flush after a poetry
line in the same verse (`\m` after `\q`). A `\b` inside a verse starts its
stanza with the next line. `lines` is written only where it says more than
`indent` does (more than one line, or a first line above 0), so a verse of
one line is written byte for byte as before. `LampVerseLines.usable` is
the one test of a list, for the reader (`LampVersePoetry.lines`), the
inspector, which warns of exactly the lists a reader drops, and the apps.

**Heading kinds.** `heading.kind`: `section`, `division`,
`superscription`, `acrostic`, `speaker`, `note`, in `headings.kind TEXT`,
NULL for a section, so a source of sections alone writes the rows it
always has. `level` stays. Core reads it as `LampHeading.kind`, a
`LampHeadingKind`, keeping the stored name as `rawKind`; a name a build
does not know is drawn as a section. The import gives each heading its
kind from the markup that made it:

- USFM `\s` a section; `\ms`, and a `\mt` inside a chapter, a division
  (a `\mt` before the first chapter is the book's title, still dropped);
  `\sp` a speaker; `\qa` an acrostic letter.
- A `\d` set as a heading, by where it stands. In the acrostic psalm every
  `\d` is a stanza's letter: the psalm follows the source's numbering, 119,
  or 118 in a Septuagint, where 119 is a Song of Ascents and its `\d` a
  title. A `\d` straight after a division's heading and ended by a section
  heading is that division's label, a division in a row of its own; one
  that runs on from a division into its psalm stays a title. Any other is
  a psalm's title, a superscription.
- A superscription is a psalm's title, so outside the Psalms it is a
  section (`\d` marks Zechariah 12's oracle and Habakkuk's prayer).
- OSIS, highest first: an acrostic title is an acrostic; a psalm title, or
  a title whose `canonical` is true, a superscription; a major section's
  first title with words a division, awaited only until that section ends;
  anything else a section. `<speaker>` is a speaker.
- A verse a source numbers 0 (USFM `\v 0`, OSIS `.0`) is verse text and
  stays verse 0, all of it, as the owner ruled for psalm titles. Only a
  SWORD module's verse-0 entry, the heading slot every chapter has, becomes
  a heading over verse 1: in the Psalms a superscription. SWORD's GBF and
  ThML titles and Zefania's captions stay sections, and no markup gives
  `note`: a converter writes it.

**Cross-references.** `verse.crossReferences: [{ label?, offset, refs:
[{ sv, ev? }], text? }]`, in `verses.cross_references_json`, NULL for a
verse with none. `refs` are in the translation's own numbering, so a
reader opens them in that translation unmapped (`LampTranslationPassage`).
They are not footnotes: an old app would draw every letter as a footnote
marker.

- *A wrong or partial link must not happen; a missed link leaves the
  text.* The import keeps `refs` only where they read exactly: an OSIS
  `osisRef` in the text's own versification; a USFM `\xt` attribute
  (`|GEN 1:1`, or `link-href` by its exact name); USFM 3.1's `\ref` by its
  location; or an `\xt` list whose every part reads as C:V under a book
  name Lamp or the source's own `\h` and `\toc` lines give. A name the two
  disagree on, or one the source gives two books, names none. A source's
  name is matched whole, never in part. Any other list keeps its text alone
  and is never read in part. The text is always kept, without the origin
  (`\xo`, OSIS `annotateRef`); an entry with neither passages nor text is
  dropped.
- *Drawn as printed.* An entry with `text` is drawn as its text, with the
  qualifiers and bracketed notes it prints, and its `refs` are the tap
  targets: a popover of the printed text and one row per passage. With no
  `text`, an app formats `refs`. Converters write `text` wherever the
  source prints one. (Coordinator's decision, from the modules converter's
  question.)

**Markers in the layout.** `LampVerseLayout.runs` lays a verse out by its
lines and gives each run the footnote and cross-reference markers it
draws, so both apps place them alike:

- A marker belongs to the run whose code points begin before it and end at
  or after it, so one at a line's start is the end of the line before.
- Inside a Character it is drawn at that Character's end; past the text it
  is dropped; it is held inside the run's drawn range.
- At one offset footnotes come before cross-references, each in the order
  stored.
- A footnote no `footnote_refs` entry names is marked at the verse's end
  (the text's length in code points), after the marks stored, in the
  notes' order (`verseApparatus`). The bundled KJV has 5,844 such verses,
  which no app marked.

**Footnotes take the shared inline set.** A note's `content` is a string,
or annotated text: `italic`, `bold`, `smallcaps`, `scripture`
(`{ sv, ev? }`, the translation's own numbering) and `link`, whose target
sits at `data.target`, as a book's and a commentary's does. A translation
holds no place a link can name, so the target always names its module by
`kind` and `module`: a commentary's passage or front matter, or a book's
section. Where that module is not installed, the words draw plain.
`LampTranslationNoteText` is the one reading; `LampVerseFootnote` keeps
`content` as the plain words, for a reader that draws no styles, and adds
`annotatedContent` and `resolvedContent`, resolved by the resolver a
book's text is drawn by. One rule holds a note to what was built before
(Codex, two reviews of commit 7; the coordinator's ruling):

- *Refuse only what the phone cannot read.* The inspector refuses a note
  only where today's phone cannot decode it, which costs it every note on
  the verse, or where its words hold a NUL. `TranslationNoteTextTests` is
  the arbiter, against a model of the phone's footnote decoder. Everything
  else that built before builds, told where doubtful.
- *The schema follows the inspector.* What builds validates and what is
  refused does not; inside `annotations` the schema states the
  well-formed shape for the five drawn types and the inspector warns.
- *The resolver enforces what is drawn.* `LampTranslationNoteText.resolve`
  and `LampVerseFootnote` keep only the five types, each with its own data,
  never a note's markers, each span widened to whole Characters.
- A note given as `{ id, text }`, which core read and the phone did not,
  compiles with a warning and is stored as `{ id, content }`, so every
  reader reads it.

The import reads a note's styles (commit 8): USFM `\fq`, `\fqa` and `\fk`
italic, `\+bd`, `\+it` and `\+sc` bold, italic and smallcaps, `\ref` a
passage where it reads by the cross-reference rule; OSIS
`<hi type="italic|bold|small-caps">`, `<catchWord>` and `<rdg>` italic, and
`<reference osisRef>` a passage in the text's own versification. Spans are
counted in code points into the words as gathered (`ImportedNoteBuilder`)
and moved once onto the words as folded; a note with no span is written as
a string, byte for byte as before.

**One reading for both apps.** `LampVerseOffsets`, `LampVerseLines` and
`LampVerseLayout` in LampModuleKit; in LampCore, `LampVerseApparatus` (a
verse's footnotes, their marks and its cross-references), read by
`chapterApparatus` and `verseStudyData`, and `LampVerseApparatus.decode`
for an app that keeps its own records and has no library (the phone): the
stored column texts in, the same apparatus out, through the one decoding
(`verseApparatus`), with its leniency: a value that does not read is none,
and nothing traps.

**What the apps draw.** A footnote's marker is a numeral, in the order the
markers stand in the verse; a cross-reference's is its label, or † where it
has none (coordinator's decision, from the phone's questions). Both apps
give the reader a setting to hide cross-reference markers (the owner's).

**Nothing new goes in a verse's `annotations_json`.** The phone decodes it
as a closed set, and one unknown type blanks every tag on the verse.

## The owner's decisions (2026-11-29)

1. A psalm's title stays verse 0 where the source gives it as text;
   `superscription` is only for a source that gives titles as headings.
2. A textual note set as a heading is a sixth kind, `note`.
3. Both apps get a reader setting to show or hide cross-reference markers.
   It is on by default: markers show until the reader turns them off.
   Footnote markers always show.
4. USFM and OSIS note styles (commit 8) are in the track.

Taken without asking: `indent: 0` lines inside a poetry verse, and commit
3's edge on old builds (below), accepted.

## Landing

- Commit 2 (code points) lands the same day as the apps' offset fixes. The
  Mac's footnote marks and the phone's tags counted Characters, so against
  a module written in code points they put a marker or a tag past its word
  in any verse with a combining mark; each fix reads offsets through
  `LampVerseOffsets`. The order is held by landing together, not by code:
  nothing in core stops an app that counts Characters from reading a new
  module. Found by Codex, reviewing commit 2. The phone keeps a user's
  earlier import in Characters, converting a verse only where every tag's
  stored text matches Characters and not code points.
- 4a and 4b (the two columns) depend on neither 2 nor 3, and landed with
  the phone's v47 migration, which copies the new columns; the phone's
  row copy drops a column it does not know (Codex, reviewing 4a).
- Commits 1, 4a and 4b are on main. The rest land as a stack, with the
  Mac's offset fix.

## What follows

- **The next bundle moves the offsets of the few verses with combining
  marks.** The bundled USFM translations go through core's collector
  (`lamp-module convert`). Over the open sources (WEB, BSB, both Brentons,
  LSG), one verse of 139,661 has such a character, the Greek Brenton's
  Hab 3:1, with no tag or note, so no verse moved. A user's own import
  moves on its next import. The bundler names its columns, so it must add
  `headings.kind` and `verses.cross_references_json` to carry them.
- **On an old build, a verse whose only poetry starts inside it gains a
  poetry object** (`{"lines": […]}`, no `indent`): an old phone starts it
  on a new line, an old Mac sets it as its own paragraph. Accepted. WEB 256
  verses, BSB 440, LSG 177. Verses gaining lines: WEB 7,045, BSB 8,151, LSG
  8,445; at most 11 in a verse.
- **NUL.** The collector drops a source's NUL as its text arrives, before
  any offset is counted. The inspector refuses a NUL in a verse's text, a
  heading's kind or a note's words, which SQLite's text binding would cut;
  a cross-reference holding one is stored escaped and whole. A precompiled
  archive whose `cross_references_json` holds a raw NUL reads its prefix,
  as GRDB's text does: an import-validation question, recorded (Codex,
  reviewing 4b).
- Over the open sources the import fills: WEB 340 cross-references (332
  with refs), Brenton 150 (text only), LSG 9,751 (1,304 with refs); notes
  styled: WEB 9 of 1,117, BSB 4,524 of 4,854 (1,242 passages), Brenton
  2,471 of 2,594. With each addition taken out, no verse or heading moved,
  and the inspector passes every entry.

Recorded edges and follow-ups, each left on purpose:

- **Reference styles.** Brenton's "Mat. 19. 4." (all 150 text only) and
  LSG's French abbreviations (8,447 of 9,751 text only) need a per-language
  abbreviation table or a dotted C.V grammar. Entries keep their printed
  text meanwhile.
- **A title kept as a heading is not searched.** Re-converted with core
  55581cb1 (the next bundle, 2026-12-01), both Brentons' psalm titles,
  `\d` before `\v 1`, became superscription headings rather than running
  into verse 1's text, as the owner's decision on kinds asks. Verse search
  reads verses, not headings, so 16 words found only in those titles are
  no longer found. Searching headings is the follow-up; nothing is lost
  from the page.
- **Compact `link-href`** (`GEN1:1`, `GEN 1:1,3`) reads as no passage.
- **A source's own name with a number and a period** (German "4. Mose")
  names no book.
- **OSIS in another versification.** A cross-reference or note passage
  whose `osisRefWork` differs from the text's keeps its text alone; mapping
  it through `LampVersification` is a follow-up.
- **`\x` inside `\f`** drops that footnote, as before cross-references were
  read (pinned in `TranslationCrossReferenceImportTests`).
- **Left plain in notes** (commit 8): an `\xt` inside a footnote
  (Brenton's 137, none of which read), `\+bk` and `\+nd`, OSIS
  `<hi type="emphasis">` and `<divineName>`, a SWORD module's note styles
  (its own reader), and a location with no chapter (BSB's Jude 18 as
  `JUD 18`); BSB's other 7 unread are in books outside the 66.
- **The book resolver can split a Character.** `LampBookTextResolver`
  styles spans and places markers by raw scalars (its covered scalars,
  marker offset, placed and drawn citations), to be fixed together; a
  translation note is widened first, so only books and commentaries are
  exposed.
  *Done, 2026-11-30:* the resolver widens each span (start back, end
  forward) and draws a footnote or page marker inside a Character at its
  end; `placedCitations` (so `drawnCitations`) and the projection read the
  same bounds, the projection in a cell's words as drawn on one line. A
  page span keeps its printed label from where its marker is drawn, and
  nothing the projection writes of its own, a join or a cell's flattened
  line break, fuses with the words beside it (a carriage return before a
  line feed, a mark after a space): it is all written by one helper
  (`LampBookDrawnText.inserted`), and search takes out every separator
  form that helper writes (Codex, two reviews).
  `LampVerseOffsets.characterRange(around:)` is the range's piece. A
  translation note draws as before. Fixtures on boundaries draw as before
  (`LampBookTextGraphemeTests`, its digest pinned from the old resolver).
- **Strong's marks.** `LampStrongsSearch.markedText` counts code points
  but does not snap a mid-Character end forward.
  *Done, 2026-11-30:* `markedText` and `LampStrongsContext.snippet` (found
  by the Mac) widen a tag to whole Characters, start back and end forward
  (`LampStrongsGraphemeTests`). And `quiz_schema.json` said a quiz
  annotation's offsets count Characters; its writer and the phone count
  code points, as core's quiz reader already did, and it now says so.
- **Other schemas still say "Character offset"** (2026-11-30):
  `commentary_schema.json` (one annotation definition, around line 341)
  and its copy in `CommentarySchemaText.swift`, though the commentary
  resolver counts code points; and `notes_schema.json`, whose count is
  unchecked. Left as written.
- **Core's commentary reader needs `sv`** (2026-11-30). The resolver
  reads a passage given by `refs` alone, and, since commit D, a
  `crossref` or `cross-reference` exactly as `scripture`;
  `annotatedScriptureLinks` reads only `sv`. A 2.3 text is stored with
  the first ref as `sv`, so the two agree there
  (`LampScriptureLinkResolverTests`); a 2.2 text, stored as written, can
  link a passage the reader does not list.
- **A snippet's window can cut a Character** (2026-11-30).
  `LampStrongsContext.snippet` trims the words either side to `window`
  code points and then to a space; with no space in the window, the cut
  can fall inside a Character.
- **Whole numbers.** `LampVerseLines`, `LampCommentaryBlocks` and the
  commentary series compiler keep their own copies, which read
  1.000000000000000001 as 1; they should use the exact
  `LampVerseCrossReferences.wholeNumber`.
  *Done, 2026-11-30:* what core reads is read by the one exact rule,
  moved to `LampJSONNumber.wholeNumber` in LampModuleKit
  (`LampJSONNumberTests`). A commentary's older-reader text is still judged
  as the phone reads it, 1.000000000000000001 as 1, by
  `LampJSONNumber.phoneInteger`, which the translation note's marker check
  shares: refused only where the phone cannot read it, so no new compile
  error.
- **A commentary's schema refuses what the phone reads.** The schema
  validator (`DraftSevenEvaluator`) reads an exact decimal exactly, so an
  annotation offset of 1.000000000000000001, which compiles and the phone
  reads as 1, is told "Expected integer". Pre-existing (2026-11-30).
- **Core-cut tag text read as stored** (2026-11-30). Core cuts a tag's
  missing `text` from the verse by code points, and both apps' check of an
  old import, which judges a verse's offset unit by whether each tag's
  text matches by Characters or by code points, counted that text as
  evidence, so a verse with combining marks and partly stored text could
  be misread. *Done, 2026-11-30:* `LampVerseAnnotation.textIsStored` says
  which a tag's text is, for a verse as imported and in the combined
  layout (`LampVerseAnnotationStoredTextTests`), for the apps' checks to
  read only stored text.
- **Personal highlights skip verse 0 on import** (`LampLibrary`, a
  highlight with verse 0 is passed over), which matters now that psalm
  titles stay verse 0. Pre-existing.

## Rejected

- **Characters everywhere.** Every reader in core, the converters and the
  bundle already counted code points, and the bundle's tags were measured
  landing by them; Characters would move every bundled Hebrew and Greek
  tag, and a Character's extent depends on the Unicode version that
  segments it.
- **UTF-16 units.** What AppKit and UIKit index by, but nothing stored
  counts them, and a reader converts for drawing anyway.
- **Snapping a poetry line's offset** as a marker is snapped. A line that
  starts inside a Character cannot be drawn; the list is dropped and the
  verse set by `indent`.
- **Every psalm title a superscription** (the plan's D10 as first written).
  A source that gives titles as verse text would lose its verse 0, which
  commentary links and readers count on; the owner kept it verse text.
- **Splitting a title off an explicit verse 0**, as the import did: it made
  verse-0 text a heading over verse 1 (found while building commit 5).
- **Cross-references as footnotes.** An old app would draw every one as a
  footnote marker.
- **Reading a reference list in part, or guessing abbreviations.** A part
  read and a part missed is a partial link; a guessed book is a wrong one.
  Both break the rule a missed link does not.
- **Always formatting `refs`.** The printed text carries qualifiers and
  notes a formatted list loses.
- **Clamping a note in a `\d` line cut off as a heading to the cut.** It
  moved the note to the end of the verse before, which the source never
  gave it; it goes with the line (Codex, reviewing commit 6).
- **A schema-first footnote.** Refusing every note the schema did not
  admit would have broken modules that built before; refusing nothing
  would have shipped notes that cost the phone a whole verse's notes.
- **Reading a note's `text` where `content` is missing, as core did.** The
  phone did not, and drew nothing; the compiler stores it as `content`.
- **A whole number by the nearest Double.** It read 1.000000000000000001 as
  1, in cross-references, notes and core's reader alike (Codex, reviewing
  commit 7).
- **A span left inside a Character.** A link over the e of a decomposed é
  styled half a Character (Codex, reviewing commit 7); a span over only a
  NUL between an e and its acute, widened after folding, styled the whole
  é and is dropped first (Codex, reviewing commit 8).
- **Each app decoding the apparatus.** The phone has no library; a second
  decoder would drift from `chapterApparatus`. One decoding serves both.
- **Leaving a note no mark names unmarked.** It was drawn nowhere.
- **A `marks` array** for a note's smallcaps and links (D8): they go in
  the note's own `annotations`.

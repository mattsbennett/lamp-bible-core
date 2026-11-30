# 0090. A translation's offsets count code points, and its verses carry lines, heading kinds and cross-references

Status: Proposed, 2026-11-29. The first two items are in the code: today's
import is pinned (`TranslationCompiledShapeTests`, over every source the
import tests read, and an env-gated digest of the open Bibles the bundle is
built from), and the collector writes code points (`LampVerseOffsets`, held
by `TranslationCodePointOffsetTests`, `LampVerseOffsetsTests` and
`LampLibraryTranslationImportTests`), and its verses carry poetry lines
(`LampVerseLines`, `LampVerseLayout` and `LampVersePoetry.lines`, held by
`TranslationPoetryLinesTests`, `LampVerseLinesTests`,
`LampVerseLinesReaderTests`, `TranslationOlderReaderTests` and the pins with
lines taken out). Heading kinds, cross-references and footnote styles are
not yet. Planned by Fable; the owner took the four
decisions below the same day. The plan's outline is in
`../RichModulesPlan.md`, "Translation track". This record is completed in
the track's last step.

## Context

A translation verse's offsets are counted three ways. Core's importer
(`TranslationCollector`, which the USFM, OSIS and SWORD readers share)
counts Characters, and cuts each annotation's `text` from `Array(text)`.
The Python converters, core's readers (`LampLibrary`'s verse annotations,
`LampStrongsAnalyzer`), the shared resolver and the Mac's annotations count
code points; 155939a measured every bundled tag landing by code point
(TAHOT 54,198, TAGNT 11,252) and none by grapheme. The Mac's footnote marks
and the phone's tags count Characters. In ASCII the three agree; in a verse
with a combining mark (pointed Hebrew, a decomposed accent) they do not,
and a reader that counts the other way marks the wrong word or drops it.

The format also loses what the sources say. A `\q` inside a verse breaks the
line in the text builder, but the line itself is lost: the verse records one
indent for the whole verse. Headings have a level but no kind, so a
section, a speaker, an acrostic letter and a psalm's title look alike.
Cross-references have no place: USFM `\x` and OSIS cross-reference notes are
dropped or kept as footnotes. And a translation's footnotes are plain
strings.

## Decision

**Code points everywhere.** Annotation `start`/`end`, `footnote_refs[].offset`
and every new offset count Unicode scalars into `content.text`, as a book's
and a commentary's do. The collector keeps counting Characters inside, where
its text builder needs them, and converts once, at the one place a verse
leaves it. Personal highlights (`sc`/`ec`) are a different store and stay in
Characters.

**A reader never splits a Character.** The collector writes offsets on
Character boundaries, so an offset inside one (between a letter and its
vowel point) can come only from outside data. A reader snaps it to a
boundary: a marker, which is an insertion point, forward to the end of the
Character holding it; a range's start back and its end forward, so the range
covers every Character it touches. `LampVerseOffsets` gives the pieces
(`characterOffset(ofScalar:)` rounds down, `isCharacterBoundary(scalar:)`
says whether to move).

One reading for both apps, in LampModuleKit: `LampVerseOffsets` turns a
code-point offset into a `String.Index`, a UTF-16 location and a Character
offset, and back; `LampVerseLines` and `LampVerseLayout` follow with the
poetry lines.

**Shapes**, offsets in code points into `content.text`:

- `verse.poetry.lines: [{ offset, indent, stanzaBreak? }]`, strictly
  ascending, each offset on a Character boundary. `indent: 0` is a flush
  line, written only in a verse that has poetry. Written only where it says
  more than `poetry.indent` does. Stored in `poetry_json`; no column.
- `heading.kind`: `section`, `division`, `superscription`, `acrostic`,
  `speaker`, `note`. Column `headings.kind TEXT`, NULL meaning `section`.
  `level` stays.
- `verse.crossReferences: [{ label?, offset, refs: [{ sv, ev? }], text? }]`,
  column `verses.cross_references_json`. `refs` are in the translation's own
  numbering; only exact references are kept, and the text always is. At one
  offset a footnote marker comes before a cross-reference.
- A footnote's `content` is a string, or annotated text in the shared inline
  set (`italic`, `bold`, `smallcaps`, `scripture`, `link`). A translation's
  `linkTarget` requires `kind` and `module`. One rule holds a note to what
  was built before (Codex, two reviews of commit 7):
  - *Refuse only what can't be read.* The inspector refuses a note only
    where today's phone can't decode it, which costs it every note on the
    verse (`TranslationNoteTextTests` is the arbiter, against a model of
    its `VerseFootnote`), or where its words hold a NUL. Everything else
    that built before builds, with a warning where it is doubtful. A note
    whose words are a string in `text`, with no `content`, which core read
    and the phone did not, is stored with them as its `content`, so every
    reader reads it.
  - *The schema follows the inspector.* What builds validates, and what is
    refused does not; inside a note's `annotations`, which readers pass
    over one at a time, the schema states the well-formed shape (bounds
    and data for the five drawn types) and the inspector warns.
  - *The resolver enforces what is drawn.* `LampTranslationNoteText.resolve`
    and `LampVerseFootnote` keep only the five types, each with its own
    data, and never draw a note's markers, however the text was decoded.
- Nothing new goes in a verse's `annotations_json`: the phone decodes it as
  a closed set, and one unknown type blanks every tag on the verse.

**The owner's decisions** (2026-11-29):

1. A psalm's title stays verse 0 where the source gives it as text;
   `superscription` is only for a source that gives titles as headings.
2. A textual note is a sixth heading kind, `note`.
3. Both apps get a reader setting to hide cross-reference markers, on by
   default.
4. USFM and OSIS note styles (`\fq`, `\fqa` italic; `\ref` scripture) are in
   the track.

Taken without asking: `indent: 0` lines inside a poetry verse; on old
builds, a verse whose only poetry starts mid-verse gains a poetry object, and
that is accepted.

## What follows

- **The next bundle build moves the offsets of the few verses with combining
  marks.** The bundled USFM translations go through core's collector
  (`lamp-module convert`), so a verse with a character of several code
  points has its tags and note markers move to where code points put them,
  and an app that still counts Characters for those (the Mac's footnote
  marks, the phone's tags) marks them a little off until it changes. Measured
  over the open sources (WEB, BSB, both Brentons, LSG): one verse of their
  139,661 has such a character, the Greek Brenton's Hab 3:1, and it has no
  tag or note, so no verse and no heading moved. A user's own imported
  Bible with pointed Hebrew or decomposed accents moves on its next import;
  one already imported keeps the old offsets until it is imported again.
- Each annotation's own `text` is now cut by code points. It was right
  before, cut by the Characters the offsets then counted; it is unchanged.
- **Poetry lines are written only where they say more than `indent`**: more
  than one line, or a first line above 0. A verse of one line is written
  byte for byte as before, and every verse's `indent` and `stanzaBreak` are
  what they were; the pins hold with `lines` taken out, `features.poetry`
  the one other field allowed to move. A line starts where its first word
  lands, so one whose space the text dropped before closing punctuation
  carries on the line before, and a verse's runs joined by single spaces are
  its text. A `\b` inside a verse, lost before, starts its stanza with the
  next line; `\m` after `\q` inside a verse is a line with `indent: 0`.
  Over the open sources, verses gaining lines: WEB 7,045, BSB 8,151, LSG
  8,445, and neither Brenton, which has no poetry markup; at most 11 lines
  in a verse. With `lines` taken out, no verse and no heading moved.
- **On an old build, a verse whose only poetry starts inside it gains a
  poetry object** (`{"lines": […]}`, no `indent`), where it had none. A phone
  from before lines then starts the verse on a new line, and a Mac from
  before them sets it as its own paragraph. Accepted (above). Over the open
  sources: WEB 256 verses, BSB 440, LSG 177.
- Readers keep a verse's lines only where `LampVerseLines.usable` does; the
  module inspector warns of any other list by the same test, so it is clean
  exactly when the reader keeps the list. Without one, a verse is set by
  `indent` alone, as before.

## Landing

The collector's code points (the track's second item) and the apps' readers
land the same day. The Mac's footnote marks and the phone's tags count
Characters, so against a module written in code points they put a marker
or a tag past its word in any verse with a combining mark; each app's fix
reads the offsets through `LampVerseOffsets` instead. The order is held by
landing them together, not by code: nothing in core stops an app that
counts Characters from reading a new module. Found by Codex, reviewing the
second item.

## Rejected

- **Characters everywhere.** Every reader in core, the converters and the
  bundle already count code points, and the bundle's tags were measured
  landing by them; Characters would move every bundled Hebrew and Greek tag,
  and a Character's extent depends on the Unicode version that segments it.
- **UTF-16 units.** What AppKit and UIKit index by, but nothing stored
  counts them, and a reader converts for drawing anyway.
- **Cross-references as footnotes.** An old app would draw every one as a
  footnote marker.

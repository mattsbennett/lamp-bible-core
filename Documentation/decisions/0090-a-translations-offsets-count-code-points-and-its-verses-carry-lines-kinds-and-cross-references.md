# 0090. A translation's offsets count code points, and its verses carry lines, heading kinds and cross-references

Status: Proposed, 2026-11-29. The first item is in the code: today's import
is pinned (`TranslationCompiledShapeTests`, over every source the import
tests read, and an env-gated digest of the open Bibles the bundle is built
from). Nothing else is yet. Planned by Fable; the owner took the four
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
  `linkTarget` requires `kind` and `module`.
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

## Rejected

- **Characters everywhere.** Every reader in core, the converters and the
  bundle already count code points, and the bundle's tags were measured
  landing by them; Characters would move every bundled Hebrew and Greek tag,
  and a Character's extent depends on the Unicode version that segments it.
- **UTF-16 units.** What AppKit and UIKit index by, but nothing stored
  counts them, and a reader converts for drawing anyway.
- **Cross-references as footnotes.** An old app would draw every one as a
  footnote marker.

# 0098. The Mac reader places a translation verse's offsets by code point

Status: Accepted, 2026-11-30. The Mac's half of core 0090's commit 2 (core
63e804b, stack tip 2accb83): Mac b82e1389..d55e7dac. Four Codex rounds.

## Context

Core's translation commit 2 made a translation verse's annotation `start`/`end` and
`footnote_refs[].offset` count code points as they leave the collector, as
core's readers and the Python converters already did. The Mac read tags by
code point already (`styledText`, the Septuagint section's marked lines), but
placed footnote marks by Swift `Character` (`LampReaderFootnoteMarks`). In a
verse with a combining mark before a note (pointed Hebrew, decomposed Greek or
e + U+0301, an emoji ZWJ sequence) the mark fell short of its word, or past the
verse's last Character and was dropped.

## Decision

- Every Mac read of a translation verse's tag or note offset goes through
  core's `LampVerseOffsets`. The reader's own offsets (a poetry run's bounds,
  a highlight) stay in Characters, as the reader made them, and reach UTF-16
  through the same struct.
- **An offset inside a Character never splits it**, as core and the phone
  read them:
  - a marker (a note's numeral) goes to the end of the Character it falls in
    (core's `characterEnd(atOrAfterScalar:)`);
  - a range (a tag, the words of Jesus, a Strong's word) covers every
    Character it touches: start back to its Character's start, end on to its
    Character's end (`wholeCharacters(fromScalar:to:)`,
    `utf16Range(fromScalar:to:)`, `wholeCharacterSpans(_:)`).
  A note pushed to a run's end by this, short of the verse's end, belongs to
  the next run, as a note at that boundary always has.
- Core's collector writes only boundaries, so this matters only for outside
  data (a converter, a hand-made module); both cases are tested.
- The helpers are a Mac extension of `LampVerseOffsets` in
  `ReaderSupport.swift`, not in core, and not in `FootnoteFieldSupport.swift`,
  which the Xcode `lamp-mcp` target also compiles without LampModuleKit.
- **A Bible imported before commit 2 keeps Character offsets** until it is
  imported again (0090). As the phone does, the tags decide a verse: it is
  read by Characters only where every tag's stored `text` is what its
  offsets cut by Characters and not by code points; every other verse is
  read as written, in code points (`LampVerseOffsetUnits`). A note's mark
  has no stored words, so it takes the verdict of the verse's tags, which
  the same import wrote. In a verse read by Characters, a tag or a mark with
  a bound outside the text is left out, as the old reader left it, never
  clamped onto it; core's mark at the code-point length (a note no mark
  names) is already in code points and is kept.
- **The edge this accepts** (core-56's decision, confirmed 2026-11-30): an
  old import's verse with no tag carrying its words, whose Character and
  code-point counts differ (a decomposed accent, pointed Hebrew without
  tags), is read in code points though it was written in Characters. Every
  mark after the first multi-code-point Character then stands one
  Character early for each extra code point before it. For `Cafe\u{301}
  noir` with a note at its end (9 Characters, 10 code points) the mark is
  drawn before the r, `noi¹r`, not inside a Character: snapping to whole
  Characters keeps a cluster whole but cannot restore the place. The verse
  is right again once its Bible is imported again. No per-module unit is
  carried, because core stores none by decision: 0090 rejected an
  `offsetUnit` flag in `meta`, which every reader would have to carry,
  with both units, forever.
- **Numbering.** A verse's notes are numbered 1, 2, 3 by where each mark is
  drawn (snapped to whole Characters), then as stored (0090). Notes at one
  place are set apart by a kern on each numeral another follows, as the
  phone does, not by a character, so 1 2 3 4 never read as 1234 and
  nothing extra is copied or read aloud; each numeral is its own link.
- **Strong's lookups, one rule.** The verse is cut at every edge of every
  widened Strong's tag, and each piece a tag covers is looked up by the keys
  of every tag covering it (`strongsSegments`): tags that widen onto one
  word are one lookup with both keys, and tags that share only a Character
  have both keys there and their own elsewhere. Marked lines join spans
  that overlap once widened, so every Character a tag covers is marked.

- **Cost.** Every lookup goes through one `LampVerseOffsets` per verse, by
  its UTF-16 and Character tables. A lookup's word is cut from the text
  being styled by the UTF-16 range those tables give, not with
  `substring(fromScalar:to:)`: core's `index(ofScalar:)`, which `substring`
  uses, walks the verse from its start for each end (reported to core).
  Strong's pieces come from one sweep over the tags' edges. Measured
  2026-11-30 on this Mac, quiet (1-minute load 3.96, no swift-frontend),
  under buildlock with a hard timeout, in an optimized (`-c release`)
  harness running base 297f852d's `styledText` tag and Strong's code and
  the fix's verbatim on the bundled LXX's 1 Kings 12:24 (985 tags, 6,160
  code points; 985 lookup runs both ways): base 4.52 and 4.59 ms per
  styling, the fix 4.28 and 4.26 ms (each the mean of 5 runs of 20
  stylings, two alternating rounds; sd at most 0.23 ms). The fix is no
  slower; round 2's `substring` cut had Codex's 38 ms against 6 ms.

## Sites

- `LampReaderFootnoteMarks.insertions` (now `fromCharacter:toCharacter:`):
  run bounds in Characters, note offsets in code points.
- `TranslationReaderView.untaggedVerseBodyText` / `markingFootnotes`: run
  bounds through `LampVerseOffsets`, one per verse body.
- `TranslationReaderView.styledText`: tags (red letter, added, divine name,
  variant, Strong's lookups and the lookup's word) widened to whole
  Characters; the red-letter overlap test on the widened ranges; highlights
  in Characters through the same struct.
- `StrongsAnalysisView.markedLine`: Strong's spans widened.
- `TranslationReaderView.footnoteLabel` / `footnoteMarks` / `markingFootnotes`:
  numerals, numbered by drawn place then as stored, kerned at one place
  (`LampReaderFootnoteMarks.numberingOrder`, `insert(_:into:label:)`).

Not changed: quiz annotations (`DevotionalsAndQuizzesView.attributedText`),
which still index by Character although core settled on 2026-11-30 that they
are code points (the writer takes Python string positions; core is correcting
`quiz_schema.json`), a Mac follow-up; personal highlights (Characters, by 0090); core's
`LampStrongsContext.snippet`, which slices code points without widening.

## Edges left, with core as owner

Codex round 4 (of four) left two, neither from this change:

- **An old import's check can be fooled by text core filled in.**
  `LampLibrary.verseAnnotations` fills a tag's missing `text` from its
  code-point offsets, so in an old import whose verse has combining marks and
  only some tags with stored words, the filled-in words count against
  Character offsets and the verse is read as written: a note can sit a
  Character early and a style cover the wrong letters. Both apps share the
  rule. Telling stored words from filled-in ones needs core (leave `text` nil
  when not stored, or say which it is); a re-import puts the verse right.
- **Notes at one place in a right-to-left verse** (the bundled TAHOT, 1 Samuel
  9:1) lay out as a left-to-right run of numerals, so 2 stands right of 1 and
  is read first. The letters before did the same. One rule for both apps is
  core's to choose.

## Rejected

- Converting note offsets to Characters and keeping the Character code: two
  conversions where one does, and the rounding would be down, inside the word.
- Splitting a Character at an inside offset: draws a mark between a letter and
  its vowel point, or colours half an emoji.

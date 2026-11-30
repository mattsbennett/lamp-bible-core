# 0101. The Mac reader trusts only stored tag words, and reads quiz annotations by code point

Status: Accepted, 2026-11-30. Mac b1c48ecb..0795d5c3 on main (on e302f63a), core db20e77
(with 74fe785). Follows core 0090 and closes the first edge record 0098 left.
Held by `VerseCodePointOffsetTests` and `QuizAnnotatedTextTests`. Reviewed by
Codex in two rounds, which found nothing in these two items.

## Context

Record 0098 made the Mac reader place a translation verse's offsets by code
point, and left an edge with core as owner and a Mac follow-up:

- **Core-cut tag text counted as evidence.** A Bible imported before core's
  collector counted code points keeps Character offsets, and the Mac's check
  (`LampVerseOffsetUnits.countsCharacters`) decides a verse's unit by whether
  each tag's `text` is what its offsets cut by Characters or by code points.
  `LampLibrary.verseAnnotations` fills a tag's missing `text` by cutting the
  verse at its offsets as code points, so that text always fits code points,
  and in a verse with combining marks and only some tags storing words it
  outvoted the stored ones: the verse was read in code points, a note stood a
  Character early and a style covered the wrong letters. Core 74fe785 added
  `LampVerseAnnotation.textIsStored` for the apps to tell the two apart.
- **Quiz annotations by Character.** The quiz page linked a question's or
  answer's references by Swift `Character`. Core settled on 2026-11-30 that
  they count code points: `quiz_schema.json` says so, and the writer takes
  Python string positions. After a combining mark or an emoji a reference was
  linked a letter or more late.

## Decision

- **Only stored words decide an old import.** `countsCharacters` reads only
  tags with `textIsStored` and non-empty `text`. A verse whose tags store no
  words is read as written, in code points, as before (0098's accepted edge).
  `inCodePoints` keeps each moved tag's `textIsStored`. `footnoteOffsets`
  takes the same verdict, unchanged.
- **Quiz annotations count code points.** `QuizAnnotatedText.attributed`
  (LampBibleMacSupport) links each annotation through one `LampVerseOffsets`
  per text, by its table-backed lookups (`utf16Range(fromScalar:to:)`: the
  Character table to widen, the UTF-16 table to place). A range inside a
  Character covers the whole Character, as the reader's tags do, so a link
  never splits a letter from its marks or half an emoji. As the phone reads
  them (iOS cd85277, 4a52c6e, `QuizText`): an annotation that is empty, starts
  before the text, ends past it or names no passage links nothing.
  `DevotionalsAndQuizzesView` calls it in place of its own Character loop.

Not in this record: 0098's second edge, notes at one place in a right-to-left
verse reading in the wrong order. Its fix, by the phone's rule (iOS 633126a),
is built but held back: Codex's second round found that the reader's generated
isolates still reach native Copy and Add Note's quotation, and that the
decision to isolate must follow the rendered paragraph's direction (continuous
paragraph flow, a stacked companion's name), not the verse's alone. It lands
with its own record.

## Sites

- `LampVerseOffsetUnits.countsCharacters`, `inCodePoints`
  (`ReaderSupport.swift`).
- `QuizAnnotatedText` (`ReaderSupport.swift`);
  `DevotionalsAndQuizzesView.quizText`.

## Tests

- `VerseCodePointOffsetTests.onlyStoredWordsDecideAnOldImport`: an old
  import's pointed-Hebrew verse, one tag storing words that fit Characters and
  one whose text core cut by code points (`textIsStored: false`), is read by
  Characters; its note and tags move to their words, and each moved tag keeps
  `textIsStored`.
- `QuizAnnotatedTextTests`: references after a decomposed accent and after a
  five-code-point family emoji are linked on their words; a range starting
  inside é or inside the emoji covers it whole; one ending at the text's end
  is linked though the text has fewer Characters than code points; one past
  the end, empty, or with no passage links nothing.

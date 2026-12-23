# Bible Module Schemas

This directory contains JSON schemas for Bible study modules used by the Lamp Bible app.

`lamp-module inspect` runs lamp-bible-core's own checks of module JSON, which follow these schemas and add what JSON Schema can't express (BBCCCVVV consistency, duplicate keys, spans), and `lamp-module build` compiles it into a `.lamp`. The three commentary examples here and the translation example are checked and compiled by the test suite; `commentary_rich_example.json` is a 2.3 volume, and `translation_example.json` a made-up translation.

## Overview

| Schema | Purpose | Examples |
|--------|---------|----------|
| `translation_schema.json` | Bible translations | KJV, BSB, ESV, NIV |
| `lexicon_schema.json` | Dictionaries and lexicons | Strong's, BDB, WSD, ISBE |
| `lexicon_mapping_schema.json` | Cross-lexicon mappings | Strong's → BDB |
| `commentary_schema.json` | Verse-keyed commentaries (per book) | NICNT Matthew, NICOT Genesis |
| `commentary_series_schema.json` | Commentary series metadata | NICNT, NICOT, WBC |
| `notes_schema.json` | User Bible notes (verse-keyed) | Personal study notes |
| `devotional_schema.json` | Longer-form content (not verse-keyed) | Sermons, devotionals, reflections |
| `book_schema.json` | Hierarchical long-form publications | Study books, monographs, reference works |
| `highlight_schema.json` | Verse highlights (translation-specific) | User highlights |
| `plan_schema.json` | Bible reading plans | Bible Companion, M'Cheyne |

All schemas share common definitions for annotations, verse references and metadata; notes, devotionals and books also share media references.

**Schema Versions:**
- Commentary: v2.3 (bodies as blocks, media, front matter as sections, declared ids and links; each unit read whole or refused). v2.2 and earlier are read as they always were.
- Lexicon: v3.0 (nested senses as the source prints its outline, every object closed; read whole or refused, and any later version refused). v2.1 and earlier are read as they always were.
- Notes: v1.1 (adds media support)
- Devotional: v1.1 (adds media support)
- Book: v1.0

---

## Translation Schema

The translation schema supports Bible translations with offset-based annotations for Strong's numbers, morphology and formatting, poetry lines within a verse, kinds of heading, cross-references, and footnotes with inline styles, passages and links. `translation_example.json` is a made-up translation showing each of these; the test suite inspects and compiles it.

### Structure

```
Module (one file per translation)
├── meta                        # Translation metadata
│   ├── id                      # Unique identifier (e.g., "KJV", "BSB")
│   ├── type                    # "translation"
│   ├── name                    # Display name (e.g., "King James Version")
│   ├── abbreviation            # Short code (e.g., "KJV")
│   ├── language                # ISO code (e.g., "en")
│   ├── textDirection           # "ltr" or "rtl"
│   ├── translationPhilosophy   # "formal", "dynamic", "optimal", "literal"
│   ├── features                # Feature flags (strongs, morphology, etc.)
│   ├── versification           # "standard", "kjv", "vulgate", or a Paratext code
│   └── versificationMappings   # Verses placed differently from it, e.g. "ROM 14:24-26 = ROM 16:25-27"
│
└── books[]                     # Bible books
    └── Book
        ├── id                  # Abbreviation (e.g., "Gen", "Matt")
        ├── name                # Full name (e.g., "Genesis")
        ├── number              # Canonical number (1-66)
        ├── testament           # "OT" or "NT"
        └── chapters[]
            └── Chapter
                ├── chapter         # Chapter number
                ├── headings[]      # Section headings
                │   └── { text, beforeVerse, level, kind? }
                └── verses[]
                    └── Verse
                        ├── v           # Verse number
                        ├── ref         # BBCCCVVV reference
                        ├── content     # { text, annotations[], footnote_refs[] }
                        ├── footnotes[] # { id, type?, content }
                        ├── paragraph   # Paragraph start marker
                        ├── poetry      # { indent, stanzaBreak, lines[] }
                        └── crossReferences[] # { label?, offset, refs: [{ sv, ev? }], text? }
```

### Verse Content

Verse content is an annotated text object:

```json
{
  "v": 1,
  "ref": 1001001,
  "content": {
    "text": "In the beginning God created the heaven and the earth.",
    "annotations": [
      {
        "type": "strongs",
        "start": 0,
        "end": 2,
        "text": "In",
        "data": { "strongs": "H7225", "morphology": "Ncfsa" }
      },
      {
        "type": "strongs",
        "start": 17,
        "end": 20,
        "text": "God",
        "data": { "strongs": "H430", "lemma": "אֱלֹהִים" }
      }
    ]
  },
  "paragraph": true
}
```

A verse's text may not hold a NUL, which the compiled module would cut the text at; the inspector refuses one, and Lamp's importer drops a source's NUL before counting any offset.

### Offsets

Every offset into a verse counts Unicode scalars (code points) into `content.text`: annotation `start` and `end`, `footnote_refs[].offset`, a poetry line's `offset` and a cross-reference's `offset`, and a footnote's own spans into the footnote's text. These are Python `str` indices, not UTF-16 units, bytes, or grapheme clusters, as in a book module. A Hebrew word with vowel points therefore counts each point: בְּרֵאשִׁית is 11, not 6. `LampVerseOffsets` (LampModuleKit) turns one into a `String.Index`, a UTF-16 location or a Character offset, and back.

An annotation's `text` is optional. Where a tag gives none, core cuts it from the verse by its offsets, and `LampVerseAnnotation.textIsStored` says which a tag's text is: only stored text tells which unit a verse's offsets were written in.

A reader never splits a grapheme cluster. Lamp's importer writes offsets on cluster boundaries, so one inside a cluster comes from other data, and a reader snaps it: a marker (an insertion point) forward to the end of the cluster holding it; an annotation's `start` back and its `end` forward, so it covers every cluster it touches. A poetry line's `offset` is not snapped: it must fall on a cluster boundary, and a list with one that does not is no list, the verse set by its `indent` alone.

### Poetry Lines

A verse's `poetry` says how it is set: `indent` for its first line, and `stanzaBreak` where a stanza starts with it. Where a verse holds more than one line, `poetry.lines` says where each begins:

```json
{
  "v": 2,
  "content": { "text": "Why do the nations rage and the peoples plot in vain?" },
  "poetry": {
    "indent": 1,
    "lines": [
      { "offset": 0, "indent": 1 },
      { "offset": 24, "indent": 2 }
    ]
  }
}
```

- Each `offset` is the line's first character. Offsets strictly ascend, and a line runs to the next one's offset.
- `indent` 1 and up is a poetry line. `indent: 0` is a line set flush, as prose, after a poetry line in the same verse (USFM `\m` after `\q`), never the first.
- `stanzaBreak: true` starts a stanza with the line.
- Words before a first offset above 0 carry on the line before, from the verse before; such a verse has no `indent` of its own.
- `lines` is written only where it says more than `indent` does: more than one line, or a first line above 0. A verse of one line is written as it always was. `indent` and `stanzaBreak` stay what they were without lines.
- A reader keeps a list only where `LampVerseLines.usable` (LampModuleKit) does, and the module inspector warns of any other; without one the verse is set by `indent` alone.
- A reader from before lines passes over them: it starts each verse with a poetry object on a line of its own, so a verse whose only poetry starts inside it starts on a new line there.
- Lamp's importer keeps each line a source marks inside a verse (USFM `\q`, `\m` after `\q`, and `\b`, which starts its stanza with the next line; OSIS `<l>`). A line starts where its first word lands: one whose space the text dropped before closing punctuation carries on the line before.

### Annotation Types

| Type | Description | Data Fields |
|------|-------------|-------------|
| `strongs` | Strong's number link | `strongs`, `morphology`, `lemma`, `gloss`, `subKey` |
| `footnote` | Footnote marker | `id` |
| `red-letter` | Words of Jesus | - |
| `added` | Added/implied words (italics) | - |
| `divine-name` | Divine name (LORD) | - |
| `selah` | Selah marker | - |
| `variant` | Textual variant | `reading`, `witnesses` |

The set is closed: an older phone decodes a verse's annotations as these types alone, and one it does not know blanks every tag on the verse. Lines, cross-references and footnote styles each have a place of their own instead.

### Section Headings

Headings are stored separately from verse text and reference which verse they precede:

```json
{
  "chapter": 1,
  "headings": [
    { "text": "Psalms 1–41", "beforeVerse": 1, "level": 1, "kind": "division" },
    { "text": "The Two Paths", "beforeVerse": 1, "level": 2 }
  ],
  "verses": [...]
}
```

A heading's `kind` says what it is; without one it is a section. `level` still orders the headings before one verse.

| Kind | What it is |
|------|------------|
| `section` | A translators' section heading. The default. |
| `division` | A major division of a book, such as a book of the Psalms, or its label. |
| `superscription` | A psalm's title, set as a heading: only in the Psalms, and only where the source gives titles as headings. A title given as verse text stays verse text, as a verse 0 does. A title-like heading outside the Psalms, such as Habakkuk's prayer, is a section. |
| `acrostic` | An acrostic letter, as over each stanza of Psalm 119. |
| `speaker` | Who speaks, as in the Song of Songs. |
| `note` | An editors' textual note set as a heading. |

- A `kind` that is not a string, or holds a NUL, is an error. One a reader does not know is a warning, and it is drawn as a section.
- Compiled, it is `headings.kind`, NULL for a section, so a translation of sections alone writes the rows it did before kinds. A translation compiled before kinds has no such column, and every heading in it is a section.
- Core reads it as `LampHeading.kind`, a `LampHeadingKind`, and keeps the stored name as `rawKind`.

Lamp's importer gives a heading its kind from the markup that made it:

- USFM: `\s` is a section; `\ms`, and a `\mt` inside a chapter, a division (a `\mt` before the first chapter is the book's title, and is dropped); `\sp` a speaker; `\qa` an acrostic letter.
- A USFM `\d` set as a heading: in the acrostic psalm, which has no title, every one is a stanza's letter. That psalm follows the source's numbering: 119, or 118 in a Septuagint's, where 119 is a Song of Ascents and its `\d` a title. One straight after a division's heading and ended by a section heading is that division's label, a division in a row of its own. Any other is a psalm's title, a superscription. A word with no small letter split off the acrostic psalm's first verse is a stanza's letter; a title split off there, such as "Alleluia.", is not.
- OSIS, highest first: an acrostic title is an acrostic; a psalm title, or a title whose `canonical` is true, a superscription; a major section's first title with words, a division; anything else a section. `<speaker>` is a speaker.
- A superscription outside the Psalms is a section.
- A verse a source numbers 0 (USFM `\v 0`, OSIS `.0`) is verse text and stays verse 0, all of it: no title is split off it. Only a SWORD module's verse-0 entry, the heading slot every chapter has, becomes a heading over verse 1, in the Psalms a superscription.
- SWORD's GBF and ThML titles and Zefania's captions are sections. No markup gives `note`; a converter writes it.

### Cross-References

A verse's `crossReferences` are the cross-references printed in it, in the order stored:

```json
{
  "v": 3,
  "ref": 43001003,
  "content": { "text": "All things were made through him." },
  "crossReferences": [
    { "label": "a", "offset": 32, "refs": [{ "sv": 1001001 }, { "sv": 58001002, "ev": 58001003 }], "text": "Gen. 1:1; Heb. 1:2-3" }
  ]
}
```

| Field | What it is |
|-------|------------|
| `offset` | Where the marker stands, from 0 to the text's length. |
| `refs` | The passages it names, `{ sv, ev? }`, in the translation's own numbering. `ev` is given only where it differs from `sv`. Empty where only the printed text is kept. |
| `label` | The printed letter. Optional. |
| `text` | The entry as printed. Optional. |

- An error: an offset that is not a whole number from 0 to the text's length; `refs` missing, or holding an `sv` or `ev` that is not a verse reference in a book from 1 to 66 with a chapter, or an `ev` before its `sv`; a `label` or `text` that is not a string.
- A warning: an entry with neither refs nor text, which a reader passes over, and an offset inside a character, which is drawn at that character's end. A key a reader does not know is passed over.
- An entry with `text` is drawn as printed, with whatever qualifiers and bracketed notes it carries, and its `refs` are what a reader opens from it. Without `text`, a reader writes out the `refs`. A converter writes `text` wherever the source prints one.
- Compiled, they are `verses.cross_references_json`, NULL for a verse with none, so a translation without them writes the rows it did before. A translation compiled before them has no such column, and reads as having none. Search indexes the verse's text alone, never a cross-reference.
- Core says whether a verse has any as `LampVerse.hasCrossReferences`, and reads them as `LampVerseCrossReference`. Each passage is a `LampTranslationPassage` carrying the translation's id, whose `link` opens it in that translation unmapped.

Lamp's importer fills them from USFM `\x` and OSIS `<note type="crossReference">`. A wrong or partial passage must not be written; a passage missed leaves the text, which is safe:

- The text is always kept, without its origin (USFM `\xo`, OSIS `<reference type="annotateRef">`) and caller. The label is a USFM caller other than `+`, `-` or `*`, or OSIS `n`.
- `refs` are kept only where they read exactly: an OSIS `osisRef`, where the note's `osisRefWork` has the text's versification; a USFM `\xt` attribute, `|GEN 1:1` or `link-href` by that exact name, its book code read as the source's `\id` lines are; USFM 3.1's `\ref` by its location; or an `\xt` list (`\xot`, `\xnt` and `\xdc` alike) whose every part reads as `C:V` under a book name Lamp or the source's own `\h` and `\toc` lines give. A name the two disagree on, or that the source gives two books, names none.
- Any other list keeps its text alone and is never read in part. An entry with neither passages nor text is dropped.

### Footnotes

A footnote's `content` is a string of plain words, or its words with annotations, in the inline set a book's and a commentary's text share:

```json
{
  "id": "f1",
  "type": "translation",
  "content": {
    "text": "Or the LORD; see Gen. 1:1 and the introduction",
    "annotations": [
      { "type": "italic", "start": 0, "end": 2 },
      { "type": "smallcaps", "start": 8, "end": 11 },
      { "type": "scripture", "start": 17, "end": 25, "data": { "sv": 1001001 } },
      { "type": "link", "start": 34, "end": 46, "data": { "target": { "kind": "book", "module": "STUDY", "section": "intro" } } }
    ]
  }
}
```

| Type | What it is | `data` |
|------|------------|--------|
| `italic`, `bold` | Emphasis, as printed | - |
| `smallcaps` | Small capitals over the capitals as written, "ORD" in "LORD" | - |
| `scripture` | A passage, in the translation's own numbering, which a reader opens in this translation unmapped | `{ sv, ev? }` |
| `link` | A place in another installed module | `{ target }` |

- `start` and `end` are code points into the note's own `text`, `end` exclusive. Annotations may come in any order and overlap. A span starting or ending inside a character is drawn over the whole character.
- A translation's `linkTarget` always gives `kind` and `module`. It can name a commentary's passage (`sv`) or front matter (`book`, `section`), or a book's section (`section`, `anchor?`). Translation notes cannot target dictionary entries. Where the named module is not installed, the words are drawn plain.
- `type` is a string or null; the four the schema names are examples, and any other is read as given.

One rule holds a note to what was built before:

- **Refuse only what can't be read.** The inspector refuses a note only where an older phone can't decode it, which costs it every note on the verse, or where its words hold a NUL: a note that is not an object; an `id` that is not a string; a `type` that is neither a string nor null; `content` missing, or not a string, an object holding its words as a string in `text`, or a non-empty list of such objects; `footnote_refs` neither null nor a list of `{ id, offset }`, each `id` a string and each `offset` a number the phone reads as whole. Everything else that built before builds, with a warning where it is doubtful: a note whose words are a string in `text`, with no `content`, which the compiler stores as its `content`, so every reader reads it (given both, `content` is the words and `text` is left as written); a note given as a list (read as one text, without styles); markers, which no reader draws, since a note cites no note; annotations that are not a list, or of a type a note does not draw (a reader passes over them); a drawn span not of whole numbers from 0, past the text, at or before its start, or starting or ending inside a character (drawn over the whole character); a passage whose `sv` or `ev` is not a verse reference in a book from 1 to 66 with a chapter, or an `ev` before its `sv`; and a link with no target naming its module by `kind` and `module`, or one that names no place a reader opens (`LampBookTextResolver.usableTarget`).
- **The schema follows the inspector.** What builds validates, and what is refused does not. Inside `annotations`, which readers pass over one at a time, the schema states the well-formed shape (for the five drawn types, offsets from 0 and their data) and the inspector warns of others. A type no reader draws keeps the looseness it always had. One number is beyond a schema: a marker offset such as 1.000000000000000001, which the phone reads as 1, builds and does not validate.
- **The resolver enforces what is drawn.** Only the five types are drawn, each with its own data, and a note's markers never are, however its text was decoded (`LampTranslationNoteText.resolve`, `LampVerseFootnote`).

Stored and read:

- Compiled, a verse's notes are `verses.footnotes_json`, stored whole: a note given as a string is stored as it always was.
- Core reads a note as `LampVerseFootnote`: `content` its plain words, as a reader that draws no styles always showed them, and `annotatedContent` the annotated text, which `resolvedContent` resolves by the resolver a book's text is drawn by (`LampTranslationNoteText`).

Lamp's importer reads the styles inside a note into its annotations, and writes a note with none as a string, as it always did:

- USFM: `\fq`, `\fqa` and `\fk` are italic, each to the next part, its own closing marker or the note's end; a verse number (`\fv`) inside one leaves it open. `\+bd`, `\+it` and `\+sc` inside a part are bold, italic and smallcaps. The origin (`\fr`) is no part of the words.
- USFM `\ref` is a `scripture` span where it reads as exactly one passage, by the rule a cross-reference's `\xt` is read by: its location, or with none its words as `C:V` under a book name Lamp or the source gives. Anything else leaves its words plain.
- OSIS: `<hi type="italic">`, `"bold"` and `"small-caps"`; `<catchWord>` and `<rdg>`, italic; `<reference osisRef>` a passage, where the note's references are in the text's versification, never the note's origin.
- Other markup inside a note is left plain: an `\xt`, `\+bk`, `\+nd`, OSIS `<hi type="emphasis">` and `<divineName>`, and a SWORD module's note styles. A USFM `\x` inside a `\f` drops that footnote.

### Markers

A verse's footnote markers are its `footnote_refs`; a footnote no entry names is read as marked at the verse's end, after the marks given, in the order the notes are stored. Its cross-reference markers are each entry's `offset`.

`LampVerseLayout.runs` (LampModuleKit) lays a verse out by its lines and gives each run the markers it draws, so every reader places them alike:

- A marker belongs to the run whose code points begin before it and end at or after it, so one at a line's start is drawn at the end of the line before.
- One inside a character is drawn at that character's end, and one past the text is dropped.
- At one offset, footnotes come before cross-references, each in the order stored.

Core reads a verse's footnotes, their markers and its cross-references together as a `LampVerseApparatus`: for one verse in `verseStudyData`, and for a chapter in `chapterApparatus`. An app that keeps its own copy of a translation's rows reads the same from the stored column texts with `LampVerseApparatus.decode`; a value that does not read is none, as it is for the library.

### Translation ID Conventions

- A translation's ID is its plain abbreviation, whether or not it carries Strong's numbers: `KJV`, `BSB`, `ESV`, `NIV`.
- Some once carried an `s` for their Strong's tags: `ASVs`, `BSBs`, `KJVs`, `WEBs`, `ESVs`, `NETs` and `ABPs`. Lamp still reads data that names them that way, through `LampTranslationID` in lamp-bible-core, and names a highlight set by a translation's first ID.

---

## Lexicon Schema

The lexicon schema supports Bible dictionaries, Greek/Hebrew lexicons, and word study resources.

### Structure

```
Module
├── meta                        # Module metadata
│   ├── id                      # Unique identifier (e.g., "strongs_greek")
│   ├── type                    # "dictionary"
│   ├── name                    # Display name
│   ├── keyType                 # Key format: "strongs-hebrew", "strongs-greek", "bdb", etc.
│   └── language                # "hebrew", "greek", "english"
│
└── entries[]                   # Dictionary entries
    └── Entry
        ├── key                 # Lookup key (e.g., "H1234", "G5678", "BDB123")
        ├── lemma               # Hebrew/Greek word form
        ├── transliteration     # Romanized form
        ├── pronunciation       # Pronunciation guide
        └── senses[]            # Different meanings/usages
            └── Sense
                ├── id                  # Sense number (1, 2, 3...)
                ├── partOfSpeech        # Grammatical category
                ├── shortDefinition     # Brief gloss
                ├── definition          # Full definition (string or annotatedText)
                ├── derivation          # Etymology
                ├── gloss               # One-word translation
                ├── usage               # Usage notes
                ├── references[]        # Bible verses where this sense occurs
                │   └── { sv, ev? }     # Verse refs in BBCCCVVV format
                ├── septuagintHebrew[]  # Hebrew words the Septuagint renders with this word
                │   └── { text, stem?, strongs? }
                └── translationUsages[] # How word is translated in Bible versions
                    └── { version, translations[] }
                        └── { word, count? }
```

### Entry Example

```json
{
  "key": "G26",
  "lemma": "ἀγάπη",
  "transliteration": "agape",
  "pronunciation": "ag-ah'-pay",
  "senses": [{
    "id": 1,
    "partOfSpeech": "noun",
    "definition": "love, i.e. affection or benevolence; specially a love-feast",
    "derivation": "from G25",
    "translationUsages": [{
      "version": "KJV",
      "translations": [
        {"word": "love", "count": 86},
        {"word": "charity", "count": 27},
        {"word": "dear", "count": 1}
      ]
    }],
    "references": [
      {"sv": 40024012},
      {"sv": 45005005, "ev": 45005008}
    ]
  }]
}
```

### Annotations

Text fields can be plain strings or `annotatedText` objects with inline annotations:

```json
{
  "text": "See also logos (G3056) in John 1:1",
  "annotations": [
    {
      "type": "strongs",
      "start": 16,
      "end": 21,
      "text": "G3056",
      "data": { "strongs": "G3056" }
    },
    {
      "type": "scripture",
      "start": 26,
      "end": 34,
      "text": "John 1:1",
      "data": { "sv": 43001001 }
    }
  ]
}
```

`start` and `end` count Unicode scalars (code points) into the field's `text`, as a verse's offsets do: Python `str` indices, not UTF-16 units, bytes or grapheme clusters, so a pointed Hebrew word counts each point. Give each annotation its `text`, the words it covers: a reader checks the offsets against it, and uses the offsets alone only where it is missing.

**Annotation Types:**
- `scripture` - Bible verse reference
- `strongs` - Strong's number reference
- `greek` / `hebrew` - Original language word
- `footnote` - Footnote marker
- `crossref` - Cross-reference to another entry
- `lexicon-ref` - Reference to another lexicon entry
- `abbrev` - Abbreviation with expansion
- `page` - Page number reference

### Version 3.0

A 3.0 lexicon (`meta.schemaVersion: "3.0"`) carries its senses as its source prints them: numbered points, lettered points under them, and so on. It is read whole: `lamp-module inspect` and `build` hold it to `lexicon_schema.json` itself and tell each place it fails at its JSON pointer, and a field the schema does not name is refused where it is written. Only a lexicon that keeps to the schema is built, and its builder then checks what the schema cannot say (below). Any version 3 or above but 3.0 and 3.1 is refused, so what a later version adds is never lost. `lexicon_example.json` shows each form.

**What it adds:**
- `senses` on a sense: the senses printed under it, in print order, at most eight levels deep.
- `label` on a sense: the mark the source prints for it (`1.`, `a.`, `Qal`), not repeated in its text.
- Each sense holds the text its source prints at its own level, and its own links. A sense holds some text (`definition`, `shortDefinition` or `gloss`), the senses under it, or both. No summary is made from children: a summary and a popover read the top-level senses, so the first top-level sense carries the head gloss and part of speech.

**Stricter than 2.1:**
- Every object is closed: meta, entry, sense, annotated text, annotation, reference, Septuagint note and translation usage.
- A sense's `id` is a string, given on every sense, and once in its entry across the whole tree.
- `meta.keyType` and `meta.language` are required. A key is printable ASCII without spaces.
- An annotation is `type`, `start`, `end`, `text` and `data`, with `text` required, and every sense field 2.1 names is kept at every level.

**What the schema cannot say, and the builder checks.** A sense's id once in its entry at every level; no sense deeper than eight levels; a sense's text not only space where it has no senses under it; each annotation's offsets a stretch of its text, and its `text` that stretch, code point for code point (a composed and a decomposed accent differ). Two faults a lookup would hide are refusals in 3.0 and warnings before: a key that reads as a Strong's number in a dictionary whose `keyType` is `headword` (a Strong's lookup never opens it), and two keys that differ only in ASCII case (a lookup matches keys without case, so one hides the other).

**Before 3.0.** A 2.x lexicon's nested senses and labels are read the same way, but not checked: `lamp-module inspect` warns once, where the first is written, that they are 3.0's.

**How it is read.** Core reads each sense with the senses under it, each holding only its own level's text, links and styles, to the same eight levels. Search finds an entry by words at any level, a quoted phrase within one text and not across two. The compiled file is unchanged: the outline lives in `senses_json`.

### Version 3.1

A 3.1 lexicon (`meta.schemaVersion: "3.1"`) is a 3.0 one whose entries may also hold an **article**: a headword's body as blocks, as a Bible dictionary prints it, with headings, paragraphs, lists, tables, figures and links. It is read whole, as 3.0 is. `lexicon_article_example.json` shows an article dictionary (`keyType: "headword"`).

**What it adds, on an entry:**
- `blocks`: the article, as the book schema's blocks, in print order (at least one), each object closed. Its annotations count code points, as a book's do.
- `division`: the printed division the article is listed under, such as a letter's page; only with `blocks`.
- An entry holds `senses`, `blocks`, or both. An article needs a headword: `lemma`, not empty. A word entry keeps its senses for a summary and a popover, its article beside them.

**Links.** A link in an article may name an entry by its key, `{ "kind": "dictionary", "entry": "temple", "anchor": "temple-courts" }`, in this lexicon (kind may then be left out) or, with `module`, another. Its `anchor` is a block id in that entry's article. A commentary's passage or front matter and a book's section are another module's places, named with `kind` and `module`.

**What the schema cannot say, and the builder checks.** An article is read as a commentary's front matter is: every block and field one the block model reads, each block id once in its entry. It cites no note, as an article has nowhere to keep one. A link to an entry of this lexicon that names no key it holds (keys matched without ASCII case, as a lookup matches them), or an anchor that is no block id of that entry's article (matched by its bytes), is warned of as a link that opens nothing.

**Before 3.1.** A 2.x lexicon's `blocks` and `division` are kept with the entry's other fields, as any field 2.x does not name is, and `lamp-module inspect` warns once that articles are 3.1's. A 3.0 lexicon refuses them, as it refuses any field it does not name.

**Pictures and recordings.** A 3.1 lexicon may give a top-level `media` list of
[media references](#mediareference). Each `image` or `audio` block and each
`media` annotation names an entry by `mediaId`. Its kind must match the
block or the annotation's `mediaType` when given. IDs are unique by byte
and filenames are unique ignoring case. Both are single names of up to 255
ASCII letters, digits, dots, underscores or hyphens, with no leading dot.
The builder warns if a module with media has an ID outside those rules.

**How it is stored.** Each article is a row of its own in `dictionary_articles` (key, title, division, print order, its blocks as written and its words for search), with its own search index, `dictionary_articles_fts`. Its entry's row keeps its headword and senses, if any; its `search_text` leaves out the article's words, so a Strong's lookup or a search of senses never scans an article. An older reader shows the headword with no body.

The optional `dictionary_articles.media_json` column holds just the entries
named by that article, once each in source order, with keys sorted. It is
NULL for an article naming none. A missing column or a list over 1 MiB
leaves the article readable without its pictures. A malformed entry in
an otherwise readable list is skipped.

---

## Lexicon Mapping Schema

The lexicon mapping schema enables cross-referencing between different lexicons (e.g., linking Strong's numbers to BDB entries).

### Structure

```
Mapping
├── meta                        # Mapping metadata
│   ├── schemaVersion           # "1.0"
│   ├── id                      # Unique identifier (e.g., "strongs_hebrew_to_bdb")
│   ├── type                    # "lexicon-mapping"
│   ├── name                    # Human-readable name
│   ├── description             # Purpose description
│   ├── source                  # Source lexicon keyType (e.g., "strongs-hebrew")
│   └── target                  # Target lexicon keyType (e.g., "bdb")
│
└── mappings                    # Map of source keys to target key arrays
    └── { "H1234": ["BDB123", "BDB124"], ... }
```

### Example

```json
{
  "meta": {
    "schemaVersion": "1.0",
    "id": "strongs_hebrew_to_bdb",
    "type": "lexicon-mapping",
    "name": "Strong's Hebrew to BDB",
    "description": "Maps Strong's Hebrew numbers to BDB entry keys",
    "source": "strongs-hebrew",
    "target": "bdb"
  },
  "mappings": {
    "H1": ["BDB1"],
    "H2": ["BDB2", "BDB3"],
    "H430": ["BDB42", "BDB43"]
  }
}
```

### Use Cases

- **One-to-many mappings**: A single Strong's number may map to multiple BDB entries when the Hebrew word has distinct meanings
- **Lexicon chaining**: Follow references from translation → Strong's → BDB → TWOT
- **Reverse lookups**: Generate inverse mappings programmatically

---

## Commentary Schema

The commentary schema supports structured verse-keyed commentaries with hierarchical organization.

### Structure

```
Module
├── meta                        # Module metadata
│   ├── id                      # Unique identifier (e.g., "NIC_Matt")
│   ├── type                    # "commentary"
│   ├── seriesAbbrev            # Series abbreviation (e.g., "NICNT")
│   ├── seriesFull              # Full series name
│   ├── title                   # Volume title (or `name`; one is required)
│   ├── description             # Module description
│   └── author, editor, publisher, year
│
├── book                        # Bible book abbreviation (e.g., "Matt")
├── bookNumber                  # Canonical book number (1-66)
│
├── abbreviations[]             # Abbreviations used in this volume
│
├── frontMatter                 # Front matter content
│   ├── dedication
│   ├── editorPreface
│   ├── authorPreface
│   ├── introduction
│   └── bibliography[]
│
├── sourceVolumes[]             # Published-volume details, checked at build time; not stored
│
├── chapters[]                  # Chapter commentaries
│   └── Chapter
│       ├── chapter             # Chapter number
│       ├── introduction        # Chapter introduction
│       │
│       │   # OPTION A: Hierarchical with sections
│       ├── sections[]
│       │   └── Section
│       │       ├── title       # "I. The Coming of the Messiah"
│       │       ├── level       # Nesting depth (1=top, 2=sub, etc.)
│       │       ├── sv, ev      # Verse range
│       │       ├── introduction
│       │       ├── subsections[]   # Nested sections
│       │       └── pericopae[]     # Passage units
│       │
│       │   # OPTION B: Flat with pericopae only
│       ├── pericopae[]
│       │   └── Pericope
│       │       ├── id          # "1:1-17"
│       │       ├── title       # "The Genealogy of Jesus Christ"
│       │       ├── sv, ev      # Verse range
│       │       ├── introduction
│       │       ├── translation # Author's translation of passage
│       │       ├── verses[]    # Individual verse commentary
│       │       └── footnotes[]
│       │
│       │   # OPTION C: Simple verse-by-verse
│       └── verses[]
│           └── Verse
│               ├── sv          # Verse ref (BBCCCVVV)
│               ├── ev          # End verse (for ranges)
│               ├── suffix      # Partial verse ("a", "b")
│               ├── translation # Verse translation
│               ├── commentary  # Commentary text
│               └── footnotes[]
│
└── indices                     # Optional lookup indices
    ├── subjects
    ├── authors
    ├── scriptures
    ├── greekWords
    └── hebrewWords
```

### Hierarchy Visual

```
Chapter 1
│
├── Section: "I. The Coming of the Messiah (1:1-2:23)"
│   │
│   ├── Pericope: "The Genealogy of Jesus Christ (1:1-17)"
│   │   ├── Introduction: "Matthew begins with a genealogy..."
│   │   ├── Translation: "The book of the genealogy..."
│   │   └── Verses:
│   │       ├── 1:1  → "The phrase 'son of David' emphasizes..."
│   │       ├── 1:2  → "Abraham was chosen by God..."
│   │       └── ...
│   │
│   └── Pericope: "The Birth of Jesus Christ (1:18-25)"
│       └── ...
│
└── Section: "II. The Early Years (3:1-4:25)"
    └── ...
```

### Pericope vs Verse

| Concept | Description | Example |
|---------|-------------|---------|
| **Pericope** | A passage unit covering multiple verses | "1:1-17", "The Genealogy" |
| **Verse** | Commentary on a single verse (or partial verse) | "1:1", "1:1a" |

**Pericopae** group verses into logical units that commentators discuss together. They typically have:
- A descriptive title
- An introduction discussing the passage as a whole
- Sometimes the author's translation of the full passage
- Then verse-by-verse commentary

**Verses** contain the actual commentary text for individual verses. The `suffix` field handles partial verses (e.g., "1:1a" and "1:1b").

### Chapter Example

```json
{
  "chapter": 1,
  "introduction": { "text": "Matthew's Gospel opens with..." },
  "sections": [{
    "id": "I",
    "title": "I. The Coming of the Messiah (1:1-2:23)",
    "level": 1,
    "sv": 40001001,
    "ev": 40002023,
    "pericopae": [{
      "id": "1:1-17",
      "title": "The Genealogy of Jesus Christ",
      "sv": 40001001,
      "ev": 40001017,
      "introduction": {
        "text": "Matthew begins with a genealogy to establish Jesus' credentials..."
      },
      "verses": [
        {
          "sv": 40001001,
          "translation": { "text": "The book of the genealogy of Jesus Christ..." },
          "commentary": { "text": "The phrase 'son of David' emphasizes Jesus' royal lineage..." }
        },
        {
          "sv": 40001002,
          "commentary": { "text": "Abraham was the father of Isaac..." }
        }
      ],
      "footnotes": [
        { "id": "1", "content": { "text": "See also Luke 3:23-38 for..." } }
      ]
    }]
  }]
}
```

### Version 2.3

A 2.3 volume (`meta.schemaVersion: "2.3"`) is read whole: a field nothing reads is refused where it is written, not left out. `lamp-module inspect` and `build` hold a 2.3 volume to `commentary_schema.json` itself, and tell each place it fails at its JSON pointer. Only a volume that keeps to the schema is built, and its builder then checks what the schema cannot say (below). So a volume's faults of shape are all told first, and a fault between values is told once its shape holds. `commentary_rich_example.json` shows each form.

**What it adds:**
- `blocks`: a body as the book schema's blocks (paragraphs, lists, tables, figures, images, audio, headings), on a verse, a section or a passage, and in a source-tracked volume on a `commentary`, `paragraph`, `bibliography` or `abbreviations` entry. A unit gives `blocks` or its plain body (`commentary`, a section's `introduction`, an entry's `content`), never both. A block's text may also spell `bold` and `italic` as annotation types of their own.
- `media`: the pictures and sounds blocks name (see [mediaReference](#mediareference)). The files are kept outside the module.
- `frontMatter.sections`: `[{ id, title, blocks, sections }]`, one row each, which search finds and a link names by `{ book, section }`, each `id` once in the book. A 2.3 front matter is its sections alone: the 2.2 fields (`text`, `content`, `dedication`, the prefaces, `introduction`, `bibliography`) are refused.
- `id` on a section or passage: the id a link's `unit` names it by, once at its verse. In 2.2 a pericope's `id` was a label, such as `1:1-17`.
- `title` on a verse note: its printed range, where that is not one run of verses.
- A `link` annotation's `data.target` can name a passage `{ sv, ev?, suffix?, unit?, anchor? }` or a volume's front matter `{ book, section, anchor? }` in this commentary or, with `kind` and `module`, in another. It can also name a book section `{ kind: "book", module, section, anchor? }` or a dictionary entry `{ kind: "dictionary", module, entry, anchor? }`. The `entry` is the key and `anchor` names a block's `id`. A `scripture` annotation keeps its own passage and can target only a commentary passage.

**Placed and filed by verse.** Each unit is filed under its own `sv`'s chapter, and a chapter's units are listed by verse, a heading before a passage before a note, otherwise as written. A section or passage gives its `sv`, and starts no earlier than the unit it is written under. A volume with `extraction.sourceTracked: true` is instead built from its passages' `content` entries in printed order (`sourceOrder`), and only such a volume gives entries or a `sourceOrder`.

**Moving a 2.2 volume to 2.3:**
- Define each note once, in the top-level `footnotes`, with an `id` and readable `content`; none under `/chapters`, and no `footnoteIds`. Cite each by a marker (`footnote_refs`) or a footnote span (`data.footnoteId`) in the text that shows it: a unit carries exactly the notes its own texts cite, and a note no unit cites is refused. A note cites no note, and front matter cites none.
- Give each section and passage its `sv` (outside a source-tracked volume).
- Drop `index` entries (a volume's `indices` remain), a split heading's `remainder` and `textEnd`, a top-level `sourceVolumes` (whose entries nothing reads), and any field the unit does not read.

**What an older reader shows.** A unit's `commentary_json` (a section's `introduction_json`) keeps one annotated text drawn from its blocks, in the annotation types an older phone knows, page points written as labels; figures and tables as their words; no pictures; no front matter.

**What the schema cannot say, and the builder checks.** `ev` no earlier than `sv`; a verse in the volume's own book and a chapter it has; a unit no earlier than the one it is in; offsets, spans, markers and a printed label's `displayPrefixLength` within their text (a block's span may run past its text, and is clipped, but not lie wholly past it), a span of some width (a page or media marker is a point; a link over no words is warned of as a dead link), and a span's `id` naming the note its `data.footnoteId` names; notes cited exactly where defined; block ids, front-matter section ids, a declared id at a verse, and one verse note per passage, each once; a volume's `meta.id`, where given, of letters, numbers, spaces, `.`, `_` and `-` (letters of any script, which a schema cannot name portably); media ids and filenames once as a Mac or phone tells names apart, and a series' media given one way; a field of a block that no reader draws. Dead links, table layout and pictures no entry lists are warnings, never refusals. `lamp-module inspect` is the authority.

**In a series.** `lamp-module build-series` installs each volume under the series' id and names, so a volume's `meta.id`, `name`, `seriesAbbrev` and `seriesFull` give way to the series'. A series keeps no volume's own `meta.description`, so a 2.3 volume that gives one is refused there.

Compiled, a 2.3 volume's units carry `blocks_json` and `declared_id`, its book `media_json`, and its front matter `commentary_front_matter` with its own search index.

**How a compiled volume is read.** Both apps and the agent read a commentary through core's reader (`LampCommentaryReader`), from a volume's file, a series file or a database holding several modules, every read scoped to the module asked for. A file built before 2.3 reads as having no blocks, front matter or media.
- **A unit's body.** Its blocks take the place of the column their older reader's copy is in, a section's `introduction_json` and any other unit's `commentary_json`, and every other text column is drawn as stored. Where none of the blocks draws anything (`blocks_json` malformed, blocks a reader cannot decode or of a kind it does not know with no content, one empty paragraph), that column's copy is drawn instead.
- **Notes.** A unit's notes are its row's `footnotes_json`, each read on its own, so one a reader cannot decode is left out and the rest kept. Their markers are numbered from 1 in the order the row stores them; an id given twice keeps its first number. A footnote span names its note by `data.footnoteId`, or by its own `id` where the data names none.
- **Front matter.** Each book's sections are read in reading order, each naming the section it sits under by that section's `id`, and one section with its blocks, read as a book section's are. Search finds front matter only where the search asks for it, a quoted phrase within a section's title or its text, not across the two. A commentary hit, of a unit or a section, carries the link that opens it, given only where that link opens the row the hit was found in.
- **Media.** Each volume's `media_json`; across a series, each media `id` once. The files are found on the device, under their plain names, in the folders the app keeps for that commentary (on a Mac, `Media/Commentaries/<module>/`).
- **Links.** A target with `unit` opens the unit at `sv` that declares that id, at its `ev` where one is given. Without `unit`, it opens the unit on exactly that passage and suffix: a verse note, then a pericope, then a section, a chapter's introduction last. Where nothing matches, the passage opens in the reader, mapped into the reading translation's numbering: a verse that translation lacks opens nothing, a range keeps its end only where it is one run there, and a psalm's title (verse 0) opens verse 1 where the translation keeps no verse-0 row. A front-matter target opens its section by `{ book, section }`, or nothing where the volume has no such section. An `anchor` names a block, or a figure's child, among the blocks a reader draws of the row found, and then of the rows below it, in order.
- **Ids** (a unit's declared id, a section's, a block's, the module's) are compared byte for byte, as they are stored: a composed and a decomposed accent are two ids. A link whose module, unit, section or suffix holds a NUL opens nothing.

---

## Commentary Series Schema

The commentary series schema provides top-level metadata for commentary series that spans multiple book volumes. Since commentaries are stored per-book, this schema captures series-level information like editor prefaces, shared abbreviations, and bibliographies.

### Structure

```
Series
├── meta                        # Series metadata
│   ├── id                      # Unique series ID (e.g., "NICNT", "WBC")
│   ├── type                    # "commentary-series"
│   ├── name                    # Full series name
│   ├── abbreviation            # Short form (e.g., "NICNT")
│   ├── description             # Series description
│   ├── editor                  # Series editor(s)
│   ├── publisher               # Publisher name
│   ├── testament               # "OT", "NT", or "both"
│   ├── language                # Primary language
│   └── website                 # Publisher/series website
│
├── editorPreface               # General editor's preface (annotatedText)
├── introduction                # "About this Series" content (annotatedText)
│
├── abbreviations[]             # Shared abbreviations across all volumes
│   └── { abbrev, expansion, category }
│
├── bibliography[]              # Shared bibliography/resources
│   └── { subsection, content }
│
└── volumes[]                   # List of volumes in the series (informational)
    └── VolumeInfo
        ├── id                  # Volume ID (e.g., "NICNT_Matt")
        ├── book                # Bible book abbreviation
        ├── bookNumber          # Canonical book number (1-66)
        ├── title               # Volume title
        ├── author              # Volume author
        ├── year                # Publication year
        └── edition             # Edition info
```

### Series vs Book Commentary

| Scope | Series Schema | Book Schema |
|-------|---------------|-------------|
| Coverage | Entire series | Single Bible book |
| Metadata | Series editor, publisher | Volume author, title |
| Abbreviations | Shared across series | Volume-specific additions |
| Bibliography | Common resources | Volume-specific citations |
| Content | No verse content | Full commentary text |

### Example

```json
{
  "meta": {
    "schemaVersion": "1.0",
    "id": "NICNT",
    "type": "commentary-series",
    "name": "New International Commentary on the New Testament",
    "abbreviation": "NICNT",
    "description": "A scholarly evangelical commentary series...",
    "editor": "Gordon D. Fee",
    "publisher": "Eerdmans",
    "testament": "NT",
    "language": "english"
  },
  "editorPreface": {
    "text": "The New International Commentary on the New Testament..."
  },
  "abbreviations": [
    { "abbrev": "BDAG", "expansion": "Bauer, Danker, Arndt, Gingrich", "category": "publication" },
    { "abbrev": "LXX", "expansion": "Septuagint", "category": "bible" }
  ],
  "bibliography": [
    {
      "subsection": "Reference Works",
      "content": { "text": "BDAG. A Greek-English Lexicon of the New Testament..." }
    }
  ],
  "volumes": [
    { "book": "Matt", "bookNumber": 40, "title": "The Gospel of Matthew", "author": "R.T. France", "year": 2007 },
    { "book": "Mark", "bookNumber": 41, "title": "The Gospel of Mark", "author": "William L. Lane", "year": 1974 }
  ]
}
```

---

## Notes Schema

The notes schema is a simplified subset of the commentary schema, optimized for personal note-taking with markdown import/export support. Notes are **verse-keyed** (tied to specific Bible passages).

### Structure

```
Module (one file per book)
├── meta                        # Module metadata
│   ├── id                      # Unique identifier (e.g., "user_notes")
│   ├── type                    # "notes"
│   ├── isEditable              # Optional boolean, defaults to true
│   ├── name                    # Display name (e.g., "My Bible Notes")
│   ├── author                  # Note author's name
│   └── schemaVersion           # Schema version (1.0)
│
├── book                        # Bible book abbreviation (e.g., "Matt")
├── bookNumber                  # Canonical book number (1-66)
│
└── chapters[]                  # Chapter notes
    └── ChapterNotes
        ├── chapter             # Chapter number
        ├── introduction        # Chapter-level notes (string or annotatedText)
        ├── footnotes[]         # Chapter-level footnotes
        └── verses[]            # Verse notes
            └── VerseNote
                ├── sv              # Start verse (BBCCCVVV)
                ├── ev              # End verse for ranges (optional)
                ├── commentary      # Note content (string or annotatedText)
                ├── footnotes[]     # Verse-level footnotes
                └── lastModified    # Unix timestamp
```

For notes and devotionals (writing), set `meta.isEditable` to `false` to compile a
read-only file (`module_meta.is_editable = 0`). Hand import and sync adoption
leave it read-only. If the library already holds that ID as an editable module,
sync merges the incoming items and publishes an editable file. Omitting the
field, or setting it to `true` or `null`, writes `1` and allows adoption. Any
other value, such as `"false"` or `0`, is an error at `/meta/isEditable`.

### Notes vs Commentary vs Devotional

| Feature | Notes | Commentary | Devotional |
|---------|-------|------------|------------|
| Verse-keyed | Yes | Yes | No |
| Complexity | Simple flat structure | Hierarchical (sections/pericopae) | Block-based |
| Scope | User notes | Published commentaries | Standalone content |
| Editing | Editable by default | Read-only | Editable by default |
| Export | Markdown round-trip | N/A | Markdown round-trip |
| One file per | Book | Book | Devotional |

### Markdown Format

Notes can be exported to and imported from markdown for editing and backup. Import/export is handled directly by the iOS app.

```markdown
---
id: user_notes
type: notes
name: "My Bible Notes"
author: "John Doe"
book: Matt
bookNumber: 40
---

# Matthew

## Chapter 1

### General Notes

Chapter-level notes about Matthew chapter 1...

### 1:1

The genealogy begins with Abraham[^1:1-1], establishing Jesus' Jewish heritage.

[^1:1-1]: See also Luke 3:23-38 for a different genealogy.

### 1:2-4

Notes covering a verse range with multiple footnotes[^1:2-1] and references[^1:2-2].

[^1:2-1]: First footnote for this range.
[^1:2-2]: Second footnote for this range.
```

**Single-file format** (all books in one file):

```markdown
[^Gen-1:30-1]: Footnote includes book abbreviation for uniqueness.
```

**Format Features:**

- YAML frontmatter preserves metadata
- `## Chapter N` headings organize by chapter
- `### General Notes` for chapter-level notes
- `### 1:1` or `### 1:2-5` for verse notes
- Footnote format: `[^chapter:verse-number]` (file-per-book) or `[^Book-chapter:verse-number]` (single file)
- Standard markdown footnote syntax: `[^id]` inline, `[^id]: text` definition

---

## Devotional Schema

The devotional schema supports longer-form content like sermons, devotionals, and reflections. Unlike notes and commentaries, devotionals are **not verse-keyed** - they are standalone documents that may reference scripture but are not organized by Bible passage.

### Key Features

- **Block-based content**: Supports paragraphs, lists (bullet and numbered), blockquotes, and headings
- **Editable by default**. Set `meta.isEditable` to `false` for a read-only writing module.
- **Markdown export**: Full round-trip support for external editing
- **Tagging and filtering**: Date field and tags for organization
- **Rich annotations**: Scripture references, Strong's numbers, links, emphasis

### Structure

```
Devotional
├── meta                        # Devotional metadata
│   ├── schemaVersion           # "1.0"
│   ├── id                      # Unique identifier (UUID recommended)
│   ├── type                    # "devotional"
│   ├── isEditable              # Optional boolean, defaults to true
│   ├── title                   # Devotional title
│   ├── subtitle                # Optional subtitle
│   ├── author                  # Author name
│   ├── date                    # User-entered date (YYYY-MM-DD)
│   ├── tags[]                  # User-defined tags for filtering
│   ├── category                # One kind, open vocabulary, stored as written and compared
│   │                           # without case; suggested: devotional, exhortation, reflection,
│   │                           # study, prayer (any case takes that spelling); "sermon" reads as exhortation
│   ├── series                  # Optional series info
│   │   └── { id, name, order }
│   ├── keyScriptures[]         # Primary scripture references
│   │   └── { sv, ev?, label }
│   ├── created                 # Unix timestamp
│   └── lastModified            # Unix timestamp
│
├── summary                     # Brief summary (string or annotatedText)
│
├── content                     # Main content (two formats)
│   │
│   │   # OPTION A: Flat array of content blocks
│   └── contentBlock[]
│       └── { type, content, level?, listType?, items[] }
│   │
│   │   # OPTION B: Structured with sections
│   └── { introduction[], sections[], conclusion[] }
│       └── Section
│           ├── id, level, title
│           ├── blocks[]        # Content blocks
│           └── subsections[]   # Nested sections
│
├── footnotes[]                 # Document-level footnotes
│   └── { id, content }
│
└── relatedDevotionals[]        # IDs of related devotionals
```

### Content Blocks

Content is organized into blocks, each with a specific type:

| Block Type | Description | Fields |
|------------|-------------|--------|
| `paragraph` | Regular paragraph | `content` (annotatedText) |
| `heading` | Inline heading | `content`, `level` (1-6) |
| `list` | Bullet or numbered list | `listType`, `items[]` |
| `blockquote` | Quote block | `content` |

### List Structure

Lists support nesting for complex outlines:

```json
{
  "type": "list",
  "listType": "numbered",
  "items": [
    {
      "content": { "text": "First point about John 3:16", "annotations": [...] }
    },
    {
      "content": { "text": "Second point with sub-items" },
      "children": [
        { "content": { "text": "Sub-point A" } },
        { "content": { "text": "Sub-point B" } }
      ]
    },
    {
      "content": { "text": "Third point" }
    }
  ]
}
```

Maps to markdown:
```markdown
1. First point about John 3:16
2. Second point with sub-items
   - Sub-point A
   - Sub-point B
3. Third point
```

### Annotation Types

| Type | Description | Data Fields |
|------|-------------|-------------|
| `scripture` | Bible verse reference | `sv`, `ev`, `refs[]` |
| `strongs` | Strong's number | `strongs` |
| `greek` | Greek word | - |
| `hebrew` | Hebrew word | - |
| `link` | External URL | `url` |
| `emphasis` | Text styling | `style` (bold/italic/underline) |
| `quote` | Quote attribution | `source` |

### Example

```json
{
  "meta": {
    "schemaVersion": "1.0",
    "id": "550e8400-e29b-41d4-a716-446655440000",
    "type": "devotional",
    "title": "The Meaning of Grace",
    "author": "John Smith",
    "date": "2024-01-15",
    "tags": ["grace", "salvation", "gospel"],
    "category": "devotional",
    "keyScriptures": [
      { "sv": 49002008, "ev": 49002009, "label": "Ephesians 2:8-9" }
    ],
    "created": 1705312800,
    "lastModified": 1705312800
  },
  "summary": "An exploration of God's grace as described in Ephesians 2.",
  "content": [
    {
      "type": "paragraph",
      "content": {
        "text": "Grace is one of the most beautiful words in Scripture...",
        "annotations": []
      }
    },
    {
      "type": "heading",
      "level": 2,
      "content": { "text": "What is Grace?" }
    },
    {
      "type": "paragraph",
      "content": {
        "text": "Paul tells us in Ephesians 2:8-9 that we are saved by grace through faith.",
        "annotations": [
          {
            "type": "scripture",
            "start": 17,
            "end": 32,
            "text": "Ephesians 2:8-9",
            "data": { "sv": 49002008, "ev": 49002009 }
          }
        ]
      }
    },
    {
      "type": "list",
      "listType": "bullet",
      "items": [
        { "content": { "text": "Grace is unmerited favor" } },
        { "content": { "text": "Grace cannot be earned" } },
        { "content": { "text": "Grace is a gift from God" } }
      ]
    }
  ],
  "footnotes": []
}
```

### Markdown Export Format

```markdown
---
id: 550e8400-e29b-41d4-a716-446655440000
type: devotional
title: "The Meaning of Grace"
author: "John Smith"
date: 2024-01-15
tags: [grace, salvation, gospel]
category: devotional
keyScriptures:
  - ref: "Ephesians 2:8-9"
    sv: 49002008
    ev: 49002009
---

Grace is one of the most beautiful words in Scripture...

## What is Grace?

Paul tells us in [Ephesians 2:8-9] that we are saved by grace through faith.

- Grace is unmerited favor
- Grace cannot be earned
- Grace is a gift from God
```

---

## Book Schema

The book schema represents a complete long-form publication in one module. It
is distinct from the 66 canonical books of the Bible and
from devotionals, which are single standalone documents. A book can contain
front matter, parts, chapters, nested sections, appendices, and back matter.

### Structure

```
Book
├── meta                        # Publication and module metadata
│   ├── schemaVersion           # "1.0"
│   ├── id                      # Unique module identifier
│   ├── type                    # "book"
│   ├── title, subtitle
│   ├── author, editor
│   ├── publisher, year, edition, isbn
│   ├── language                # BCP 47 language tag
│   ├── textDirection           # "ltr" or "rtl"
│   ├── copyright, license
│   ├── tags[]
│   └── coverMediaId            # Optional reference into media[]
│
├── sections[]                  # Ordered, recursive publication structure
│   └── Section
│       ├── id                  # Unique within the book
│       ├── type                # front-matter, part, chapter, section,
│       │                       # appendix, back-matter, or other
│       ├── number              # Optional displayed number/label
│       ├── title, subtitle
│       ├── order               # Optional explicit sibling order
│       ├── keyScriptures[]     # Optional { sv, ev?, label } references
│       ├── content[]           # Paragraph/list/quote/heading/table/media/figure blocks
│       └── sections[]          # Nested sections
│
├── footnotes[]                 # Book-wide footnote definitions
└── media[]                     # Images/audio referenced by ID
```

Each section must have content or child sections. Section IDs only need to be
unique within their module; the bundler namespaces them when writing SQLite.
Array order is authoritative unless a section supplies an explicit `order`.

Annotation `start`/`end` and `footnote_refs[].offset` are Unicode scalar
(code point) offsets into `text`: Python `str` indices, not UTF-16 units,
bytes, or grapheme clusters. A Hebrew word with vowel points therefore counts
each point.

A book's `link` annotation can name a dictionary entry with
`data.target` set to `{ "kind": "dictionary", "module": "words", "entry": "temple", "anchor": "courts" }`.
The `module` is the dictionary's declared ID and `entry` is the key. The optional
`anchor` names a block in that entry's article. A `scripture` annotation can
target only a commentary passage.

A `page` annotation marks where a printed page begins. Its `pageNum` is the
page number printed in the source: an integer, or a lower-case roman numeral
string such as `"xiv"` for front matter. An unnumbered page between numbered
ones takes its place in their sequence. A page outside any printed sequence,
as in a source without printed page numbers, has no `page` annotation.

A `smallcaps` annotation covers the capitals as written ("ORD" in "LORD"); a
`superscript` covers what the source prints raised, as its `sup`. A reader that
does not know either draws the words plainly, and an older reader's copy of a
commentary's blocks leaves both out.

A list item may give the mark its source prints for it as `label` (`"1.2."`,
`"(a)"`), taken out of its `content`; a reader numbers or bullets an item
without one itself, as a reader from before labels does every item. Search and
an older reader's copy of a commentary's blocks read neither the label nor the
marks a reader adds.

Tables use a semantic grid rather than flattened display text. A table block
contains `columnCount` and ordered `rows`; each row contains cells with
annotated `content`, a zero-based `column`, optional `header`, and optional
`colSpan`/`rowSpan`. Empty and spanning cells therefore retain the source
layout, while scripture and footnote annotations remain attached to the text
inside each cell. A cell's `rowSpan` reaches down over its columns in
the rows below, which leave those columns out or hold a blank cell there: no
text, and nothing but `column`, `colSpan` and `rowSpan`. Any other cell there
— with words, a footnote, a `label`, `header` — stops the span above it, and
the inspector warns of it: a span never hides what a cell holds.

```json
{
  "type": "table",
  "columnCount": 2,
  "rows": [
    {
      "cells": [
        {
          "content": { "text": "Prophecy" },
          "column": 0,
          "header": true,
          "colSpan": 2
        }
      ]
    },
    {
      "cells": [
        { "content": { "text": "Daniel 2" }, "column": 0 },
        { "content": { "text": "Irenaeus" }, "column": 1 }
      ]
    }
  ]
}
```

### Example

```json
{
  "meta": {
    "schemaVersion": "1.0",
    "id": "example-study-book",
    "type": "book",
    "title": "An Example Study Book",
    "author": "Example Author",
    "language": "en"
  },
  "sections": [
    {
      "id": "part-1",
      "type": "part",
      "title": "Part One",
      "sections": [
        {
          "id": "chapter-1",
          "type": "chapter",
          "number": 1,
          "title": "Beginnings",
          "keyScriptures": [
            { "sv": 1001001, "ev": 1001003, "label": "Genesis 1:1-3" }
          ],
          "content": [
            {
              "type": "paragraph",
              "content": {
                "text": "The opening words point us to Genesis 1:1.",
                "annotations": [
                  {
                    "type": "scripture",
                    "start": 30,
                    "end": 41,
                    "data": { "sv": 1001001 }
                  }
                ]
              }
            }
          ]
        }
      ]
    }
  ]
}
```

### Figures

A `figure` block is one printed object, such as a map, chart or diagram, with its
parts: an optional `id`, `role` (not interpreted), `title`, `subtitle`,
`caption` (one, over all its images), `children` (images, paragraphs, lists,
tables and headings, in printed order; never a figure), `notes` and a
`legend`. Several images are consecutive `image` children carrying only their
`alt`. A later titled part of a figure starts with a `heading` child.

Today's book readers know no figures, and draw a block of a type they don't
know as its `content`. So when a book is built, the compiler writes a figure's
own words into its stored `content`: its title, subtitle and caption, each
child, its notes and legend, as a reader that knows figures draws them, with
their annotations. A row's cells are joined by `│` there, and by a space in
search text. Search reads the stored `content` too. A figure's `content` is the compiler's: one given beside the
parts is replaced, and `lamp-module inspect` warns of it. A figure with no
words, only pictures, is stored with no `content`, and today's readers show
nothing for it. Every other block, and every other key of a figure, is stored
as written. `lamp-module inspect` warns of what a figure holds that no reader
draws, and so its stored words leave out: a figure inside it, a key the block
model doesn't read (an image's alternative text belongs on its `media` entry),
and a field of the figure or a child that isn't drawn, such as a table's
`caption`. These are warnings: the book still builds.

### In a compiled module

The SQLite representation uses `book_modules`, `book_sections`, and
`book_sections_fts`. Nested sections are flattened with `parent_id`, `depth`,
and `order_index`, while each section's rich content remains JSON.

---

## Highlight Schema

The highlight schema stores user verse highlights. Each file is associated with a specific translation, since character offsets depend on the exact verse text.

### Structure

```
Highlights
├── meta                        # Highlight file metadata
│   ├── schemaVersion           # "1.0"
│   ├── id                      # Unique identifier
│   ├── type                    # "highlights"
│   ├── name                    # Display name (e.g., "My Highlights")
│   ├── description             # Optional description
│   ├── translationId           # Associated translation (e.g., "ESV", "BSB")
│   ├── created                 # Unix timestamp
│   └── lastModified            # Unix timestamp
│
└── verses[]                    # Verses with highlights
    └── VerseHighlights
        ├── ref                 # Verse reference (BBCCCVVV)
        └── highlights[]        # Array of highlight spans
            └── Highlight
                ├── sc          # Start character offset (0-indexed)
                ├── ec          # End character offset (exclusive)
                ├── style       # Style ID (maps to app-defined colors)
                └── color       # Optional color hint for import/export
```

### Example

```json
{
  "meta": {
    "schemaVersion": "1.0",
    "id": "my_highlights_esv",
    "type": "highlights",
    "name": "My Highlights",
    "translationId": "ESV",
    "created": 1705312800,
    "lastModified": 1705312800
  },
  "verses": [
    {
      "ref": 43003016,
      "highlights": [
        { "sc": 0, "ec": 16, "style": 0, "color": "yellow" },
        { "sc": 24, "ec": 35, "style": 1, "color": "blue" }
      ]
    },
    {
      "ref": 45008028,
      "highlights": [
        { "sc": 0, "ec": 52, "style": 0, "color": "yellow" }
      ]
    }
  ]
}
```

In this example for John 3:16 ("For God so loved the world..."):
- First highlight: characters 0-16 ("For God so loved") - yellow (style 0)
- Second highlight: characters 24-35 ("gave his only") - blue (style 1)

### Styles and Colors

- `style` (required): Integer ID that maps to app-defined highlight styles
- `color` (optional): Color hint for import/export portability

The app defines what each style ID means (color, underline, etc.). The `color` field is a hint for when highlights are imported - the app can map it to the closest matching style.

### Translation Association

Highlights are tied to a specific translation because:
- Character offsets depend on exact verse text
- Different translations have different word counts and positions
- Importing highlights to a different translation would require remapping

When exporting/importing highlights, the `translationId` must match.

---

## Plan Schema

The plan schema supports Bible reading plans, organizing daily reading assignments across a full year (366 days).

### Structure

```
Plan
├── meta                        # Plan metadata
│   ├── schemaVersion           # "1.0"
│   ├── id                      # Unique identifier (e.g., "bible_companion")
│   ├── type                    # "plan"
│   ├── name                    # Full plan name
│   ├── description             # Brief description
│   ├── author                  # Plan author
│   ├── source                  # Source work or edition
│   ├── license                 # Content licence or public-domain status
│   ├── fullDescription         # Extended description/introduction
│   ├── duration                # Number of days (typically 366)
│   └── readingsPerDay          # Typical readings per day
│
└── days[]                      # Daily reading assignments
    └── PlanDay
        ├── day                 # Day number (1-366)
        └── readings[]          # Reading assignments
            └── Reading
                ├── sv          # Start verse (BBCCCVVV)
                └── ev          # End verse (BBCCCVVV, use 999 for "end of chapter")
```

### Example

```json
{
  "meta": {
    "schemaVersion": "1.0",
    "id": "bible_companion",
    "type": "plan",
    "name": "Bible Companion",
    "description": "Read through the Bible in one year with OT, NT, and Psalms/Proverbs daily.",
    "author": "Robert Murray M'Cheyne",
    "source": "M'Cheyne Bible reading plan",
    "license": "Public Domain",
    "duration": 366,
    "readingsPerDay": 4
  },
  "days": [
    {
      "day": 1,
      "readings": [
        { "sv": 1001001, "ev": 1001999 },
        { "sv": 40001001, "ev": 40001999 },
        { "sv": 15001001, "ev": 15001006 },
        { "sv": 20001001, "ev": 20001007 }
      ]
    },
    {
      "day": 2,
      "readings": [
        { "sv": 1002001, "ev": 1002999 },
        { "sv": 40002001, "ev": 40002999 },
        { "sv": 15001007, "ev": 15002012 },
        { "sv": 20001008, "ev": 20001019 }
      ]
    }
  ]
}
```

### Verse Reference Convention

- Use `999` for the verse number to indicate "end of chapter"
- Example: `1001999` = Genesis 1 (entire chapter)
- This avoids hardcoding verse counts that may vary by versification

---

## Verse Reference Format (BBCCCVVV)

All verse references use an 8-digit integer format:

```
BBCCCVVV
││└──┴── Verse (001-176)
│└────── Chapter (001-150)
└─────── Book (01-66)
```

**Examples:**
- `01001001` = Genesis 1:1
- `40001001` = Matthew 1:1
- `43003016` = John 3:16
- `66022021` = Revelation 22:21

**Book Numbers:**
- 01-39: Old Testament (Genesis through Malachi)
- 40-66: New Testament (Matthew through Revelation)

**Special Values:**
- Verse `999` = "end of chapter" (used in plans to avoid hardcoding verse counts)

---

## Shared Definitions

Several definitions are shared across multiple schemas:

### annotatedText

Used in: translations, lexicons, commentaries, notes, devotionals

```json
{
  "text": "God's love for the world is the theme of John 3:16.",
  "annotations": [
    {
      "type": "scripture",
      "start": 41,
      "end": 50,
      "text": "John 3:16",
      "data": { "sv": 43003016 }
    }
  ],
  "footnote_refs": [
    { "id": "1", "offset": 51 }
  ]
}
```

### annotation

Common annotation types across schemas:

| Type | Used In | Purpose |
|------|---------|---------|
| `scripture` | All | Bible verse reference |
| `strongs` | All | Strong's number |
| `greek` / `hebrew` | Lexicon, commentary | Original language |
| `footnote` | Translation, commentary | Footnote marker |
| `crossref` | Lexicon, commentary | Cross-reference |
| `lexicon-ref` | Lexicon, commentary | Link to lexicon entry |
| `abbrev` | Commentary | Abbreviation expansion |
| `bold` / `italic` | Commentary | Printed emphasis |
| `link` | Devotional | External URL |
| `emphasis` | Devotional | Bold/italic/underline |
| `quote` | Devotional | Quote attribution |
| `media` | Notes, devotionals, books | Embedded image or audio |

### footnote

```json
{
  "id": "1",
  "content": {
    "text": "Footnote text with optional annotations",
    "annotations": [...]
  }
}
```

### mediaReference

Used in: notes (v1.1+), devotionals (v1.1+), books, commentaries (v2.3), lexicons (v3.1)

In a 2.3 commentary an entry is closed to the fields below (the sample's `caption` is a block's, not an entry's), and its `id` and `filename` are each one plain name: ASCII letters, digits, `.`, `_` and `-`, not starting with `.`, 255 bytes at most, in no folder.

Media references allow embedding images and audio files in module content. The files are not part of the JSON or the compiled module; see [Media in compiled modules](#media-in-compiled-modules).

```json
{
  "id": "550e8400-e29b-41d4-a716-446655440000",
  "type": "image",
  "filename": "fig-1.jpg",
  "mimeType": "image/jpeg",
  "size": 245000,
  "width": 800,
  "height": 600,
  "alt": "Map of ancient Jerusalem",
  "caption": "The city of Jerusalem in the first century",
  "created": 1705312800
}
```

**Image-specific fields:**
- `width`, `height`: Image dimensions in pixels
- `alt`: Alt text for accessibility

**Audio-specific fields:**
- `duration`: Duration in seconds
- `waveform`: Array of normalized samples (0-1) for visualization
- `transcription`: Optional speech-to-text content

### media annotation

Media annotations are used to embed images and audio inline within text:

```json
{
  "type": "media",
  "start": 0,
  "end": 0,
  "data": {
    "mediaId": "550e8400-e29b-41d4-a716-446655440000",
    "mediaType": "image",
    "caption": "Optional caption text",
    "alignment": "center"
  }
}
```

**Data fields for media annotations:**
- `mediaId`: Reference to item in top-level `media` array
- `mediaType`: "image" or "audio"
- `caption`: Optional caption text
- `alignment`: Image alignment ("left", "center", "right", "full")

### Top-level media array

The schemas that support media (notes, devotionals, books, commentaries from v2.3 and lexicons from v3.1) have a top-level `media` array containing all media references used in that module:

```json
{
  "meta": { ... },
  "content": { ... },
  "media": [
    {
      "id": "img-001",
      "type": "image",
      "filename": "diagram.png",
      "mimeType": "image/png",
      "width": 1200,
      "height": 800
    },
    {
      "id": "audio-001",
      "type": "audio",
      "filename": "pronunciation.m4a",
      "mimeType": "audio/mp4",
      "duration": 3.5,
      "waveform": [0.1, 0.3, 0.8, 0.5, 0.2]
    }
  ]
}
```

### Media in compiled modules

A `.lamp` is a single compressed SQLite database (raw DEFLATE, written by `lamp-module build`),
so it carries a module's media references but not the images or audio themselves. The files
travel by their own sync path:

- **Books**: `BookMedia/<module>/<path>`, landing in the app's `Media/Books/<module>/`.
- **Devotionals**: `DevotionalMedia/<module>/<writing>/<file>`.
- **Notes**: `NoteMedia/<module>/<verse>/<file>`.
- **Lexicons** (3.1) use `DictionaryMedia/<module>/<file>`, with one plain name each for the module and file. The Mac uses `Media/Dictionaries/<module>/` and the phone uses `DictionaryMediaCache/<module>/`. A shared lexicon carries no picture or recording bytes.
- **Commentaries** (2.3): `CommentaryMedia/<module>/<file>`, the module id and the file each one plain ASCII name, landing in the Mac's `Media/Commentaries/<module>/` and the phone's `CommentaryMediaCache/<module>/`. A series' volumes share one folder. A commentary whose id is not a plain name syncs no pictures.

In the compiled database, devotional content and notes link a file as `![caption](media/<id>)`,
and the matching entries are in `devotional_entries.media_json` and `note_entries.media_json`.
Those folders carry what the reader writes in Lamp. Nothing yet places a published notes
module's files there, so its references reach the app without their images.

**A `.lamp` being shared may carry its files.** A book's, commentary's or dictionary's `.lamp` exported with
its media (the Mac's export, or `lamp-module embed-media <module.lamp> <media folder> <output.lamp>`)
holds a `module_media` table: one row per file, `path` (as sync names it, under the module's
folder), `size`, `sha256` and `bytes`. An import checks the table whole, places each file where
sync would and never over one already there, and stores the module without it. A `.lamp` in a
library or on the server never holds the table, and no compiler writes it. On any other kind the
table is dropped and its files skipped. See `Documentation/decisions/0149-*`.

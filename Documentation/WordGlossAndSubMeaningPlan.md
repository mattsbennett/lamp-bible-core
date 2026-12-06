# Word gloss and sub-meaning key

Carry each word's English gloss and STEPBible's sub-meaning number from TAHOT and TAGNT into
the bundled Hebrew and Greek texts. Show the gloss in the existing word panels on Mac and iOS,
and use the sub-meaning number to open a lexicon at the right entry or sense. There is no
interlinear view.

## Decisions (owner, 2026-12-05)

- Lexicon lookup is unchanged. A word's `strongs` stays the plain normalised number (G2424,
  H7225), and every lexicon, user dictionaries included, is looked up by it. The sub-meaning
  number goes in a new field beside it.
- Two new optional keys go in a word's `data`. Apps that don't know them ignore them.
  - `gloss`: the word's English in this verse. Greek takes TAGNT's "English translation"
    column. Hebrew takes TAHOT's "Translation" column. Square brackets are dropped but their
    words kept, `<…>` is dropped, as are verse markers (`[11]`, `(39)`, `{14.24}`), `¿` and
    trailing punctuation. A Hebrew pronoun suffix that is its word's possessive, by the
    grammar column, opens that word's phrase (`to/ husband/ her` → "to her husband"); an
    object stays where it is.
    A word with no gloss gets no key.
  - `subKey`: the lettered dStrong (G2424I, H1254A), unpadded, the letter's case kept
    (H2148z and H2148Z are two people). It is written only when some key has a letter. It
    is read from the same keys as `strongs`, so it always reduces to it, key for key.
- STEPBible's sub-meaning labels (TAGNT's "Sub-meaning" column, TAHOT's expanded tags) are
  **not** carried. They make doctrinal judgements: κύριος is labelled "God" 510 times,
  including Luke 22:38, where the disciples address Jesus. Reviewing about 830 distinct labels
  isn't worth it when the key alone does the lookup. For unlettered Greek words that column
  also holds OpenGNT's contextual gloss, which has no stated licence.
- TBESH is not bundled: its definitions need Online Bible's permission. Its two number
  columns (dStrong → eStrong) may be read to map Hebrew words to BDB. They are numbers, not
  definitions, and the TBESG converter already reads that file.
- No match means the lexicon opens at the top, as today.

## Facts

Measured by the planner and spot-checked.

- Hebrew: 305,478 words. By the plain key, 79.5% reach a single BDB entry. With the lettered
  numbers, 96.0% do:
  - 14.0% where the letter equals OpenScriptures' aug letter in `LexicalIndex.xml`;
  - 2.5% through TBESH's eStrong column.

  The remainder: 2.0% have no BDB entry, 1.9% are entries Aquifer splits into two keys, and
  0.13% stay ambiguous.
- Greek: only 3 of TBESG's 10,847 entries have more than one sense (G1, G2424, G2501), so
  for Greek the sense pick rarely moves the view. G2424I is Joshua son of Nun, G2424K the
  Joshua of Luke 3:29, and G2424G and G2424H are Jesus. TBESG gives G2424G–J one definition,
  so Heb 4:8's G2424I picks the first sense, as today; only G2424K (Luke 3:29), G2501O and
  G1H move the view.
- TAHOT and TAGNT reach the apps through the Python bundler, which stores annotations as they
  are. Core reads them in `LampLibrary.verseAnnotations(from:verseText:)`.
  `LampTranslationImport.swift` handles user imports and doesn't change.
- iOS's `getReverseLexiconMappings` reads rows in id order, and callers take `.first`. Lettered
  mapping rows must therefore have higher ids than every plain row.
- `LampLibrary.lexiconMappings(sourceKey:)` upper-cases its key, so a mapping row for H2148z
  would also answer H2148Z, a different person. Item 5 writes no row for a lowercase-letter
  key; such words open BDB at the top, as today.
- Core's dictionary compiler carries a sense's unknown keys (`normalizedSense`), so a reader's
  own lexicon keeps `subMeanings` too; only the decoding into `LampDictionarySense` is new.
- Size: about 15.5 MB more unpacked (+1.9%) and about 3 MB more in the archive.
- Separate defect, not in scope: 6,084 TAHOT words carry an H9xxx prefix code as `strongs`,
  which contradicts the converter's docstring and CONTENT_RIGHTS.md.

## Items

1. **Done (modules b744af6):** the converter writes `gloss` and `subKey`. The
   outputs are not regenerated until item 9.
2. **Done (core):** `LampVerseAnnotation` and `LampAgentAnnotation` carry `gloss`
   and `subKey`; schema, README, GLOSSARY and record 0157 say so.
3. **Done (modules):** TBESG senses list their lettered numbers in
   `subMeanings` (113 of 10,850 senses), in the subKey's form and case.
4. **Done (core):** `LampDictionarySense.subMeanings`, both sense schemas, and
   `LampSubMeaning`: `key(for:strongs:subKey:)` gives a word's lettered number for one plain key,
   and `pick(subKey:entries:letteredTargets:)` gives the entry and outline row to open, or nil.
   The apps pass `lexiconMappings(sourceKey:)` of the lettered key as `letteredTargets`.
5. **Done (modules):** `scripts/stepbible_dstrong_bdb_mapping.py` writes
   `outputs/bdb_aquifer/stepbible_dstrong_hebrew_to_bdb_mapping.json`: 1,369 lettered numbers
   through TBESH's eStrong letter to the index's aug letter, each narrowing its plain number's
   targets and not contradicted by BDB's own citations of its TAHOT verses. With it about 96% of
   TAHOT's words reach one BDB entry. It reads the BDB model, lexicon and plain mapping, so it
   is rerun after the peer's BDB rebuild.
6. **Done (modules):** CONTENT_RIGHTS.json/.md (record
   `stepbible_dstrong_hebrew_to_bdb`, cleared), the README, and the TBESG and TAHOT/TAGNT notes.
7. **Mac.** The gloss appears with the morphology in the verse inspector. The lexicon link
   carries `subKey`, and the pane scrolls to the picked entry or sense.
8. **iOS.** The gloss appears in the word view, and the lexicon pick scrolls to it. Tests go
   in a new file.
9. **The held bundle rebuild, with the BDB peer.** Add the lettered mapping after the plain one
   (the row-id order above), then check Gen 1:1 (H1254A opens "create"), Luke 3:29 (G2424K
   opens the second Joshua sense), and an older app build against the new bundle.

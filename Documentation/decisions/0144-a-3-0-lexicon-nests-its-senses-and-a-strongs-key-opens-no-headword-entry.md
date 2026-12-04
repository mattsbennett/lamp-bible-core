# 0144. A 3.0 lexicon nests its senses, and a Strong's key opens no headword entry

Status: Proposed, 2026-12-03. `../LexiconNestedSensesPlan.md`, planned by
Fable and approved by the owner. Item 1 (a Strong's key opens no headword
entry) is held by `LampDictionaryHeadwordTests`, item 2 (the key checks) by
`LampDictionaryKeyCheckTests`, item 3 (one count) by
`LampDictionaryAnnotationOffsetTests`, items 4 (the tree in the model)
and 5 (every level read) by `LampDictionarySenseTreeTests`, item 6 (the 3.0
schema and its gate) by `LexiconSchemaTests`.

## Context

BDB's source marks an outline: numbered points, and lettered points under
them. A 2.x lexicon has one flat list of senses, so a converter either
flattens the outline or drops it. The owner chose to carry it in the
lexicon itself (3.0), and article bodies in a later 3.1, rather than in a
new module kind for article dictionaries. A new kind would have cost a whole
kind's wiring in core and both apps and a second copy of the book reader,
and an old phone, which tells a module's kind by its tables, would still
have installed one holding `dictionary_entries` as a dictionary.

Article dictionaries are keyed by headword (`keyType: "headword"`), and the
exact-key read, `dictionaryEntries(keys:moduleIDs:)`, matched a key in every
dictionary, whatever its key type, so an article keyed `G26` would answer a
Strong's lookup.

## Decision

- **A Strong's key opens no headword entry.** A dictionary whose key type
  is `headword` (`LampDictionaryKeyType`) is asked for the keys that are not
  Strong's keys (`LampStrongsKey.typedKey`) only. Any other key opens it, as
  a search hit, an entry link and the agent's lookup do. The key type is
  read where the module's kind of file keeps it: a bundled lexicon's in the
  bundle's `lexicons.key_type` for it, an installed file's in its
  `module_metadata.key_type`, chosen by where the module comes from rather
  than by which tables the file holds (an installed file with an empty
  `lexicons` table was read from that, and answered a Strong's key; found
  by Codex). A key type missing, not
  text, or kept nowhere is not headword, so every dictionary written before
  reads as before.

- **Keys a reader would miss are warned of where they are written.** The
  inspector warns of a key that reads as a Strong's number in a headword
  dictionary, since a Strong's lookup never opens it, and of two keys equal
  under SQLite's NOCASE, which folds ASCII letters only, since a lookup
  takes them for one. Warnings in 2.x, which has an installed base; no
  measured file trips either. The Strong's key's shape moved to
  LampModuleKit (`LampStrongsKeyShape`) for the inspector to read it, and
  `LampStrongsKey` forwards to it.

- **A lexicon annotation counts code points, everywhere.** Its `start` and
  `end` index the field's `text` by Unicode scalar, as a verse's do (0090).
  Core's styles and the phone already read them so, and every lexicon the
  modules repository writes was written so; core's fallback for an
  annotation without `text` alone counted Characters, so a link after a
  pointed word cut a different word. It counts code points now, and the
  schema and its README say so.

- **A sense holds the senses printed under it, and only its own level's
  text and links.** `LampDictionarySense` gains `id`, `label` (the printed
  mark) and `children`, read from a sense's `senses` to a depth of 8, the
  most 3.0 builds, so no file makes the reader recurse without end. A
  sense's `senses` are taken out before its links and styles are read,
  since those readers walk every value they are given and would have made a
  child's links its parent's. `LampDictionaryResult.outline` gives every
  sense at its depth in print order, for both apps to draw as indented rows,
  and `summary`, what a popover shows, reads top-level senses only. Core and
  the phone's bundled dictionaries read senses through the one reader. Codex
  found three faults in the first cut, each now held by a test: a child's
  styles were read for the first time, and a style with offsets past its
  text overflowed and trapped the lookup, as a top-level one always could
  (offsets past the text are dropped now); a child's field written null hid
  its other spelling, which the compiler drops for a top-level sense only
  (the reader skips a null at every depth, for text and styles alike); and
  the agent, reading top-level senses, lost a link printed under one, which
  had been its parent's (the agent's sense now carries its `label` and the
  `senses` under it).

- **Search and the agent read every level.** An entry's search text holds
  each sense's words and then those of the senses under it, in print order;
  unified search's snippet, gloss names and Strong's filter read the whole
  outline (`LampDictionaryResult.everySense`); the Septuagint's Hebrew is
  gathered from every level; and the agent's sense carries its `label` and
  the `senses` under it. The compiler makes a child sense as it makes a
  top-level one, its other spellings folded and its nulls dropped, so
  search finds one spelling at every depth. The texts in an entry's search
  text, and in the Strong's filter's, are parted by " • " rather than a
  space, so a quoted phrase is found within one text and not across two (a
  sense ending "scarlet" and the next beginning "thread"), and the filter
  and snippet read a sense's short definition, which may be its only text.
  Both found by Codex on the second round, which closed the loop.

- **A 3.0 lexicon is read whole or refused, and any later version is
  refused.** `lexicon_schema.json` branches on `schemaVersion` as the
  commentary schema does on 2.3: a 3.0 lexicon is held to a closed branch
  (every object closed; a sense's `id` a string; `keyType` and `language`
  required; a key printable ASCII without spaces; an annotation's `text`
  required; a sense holding text or senses), and anything else to the 2.1
  schema as it was. The inspector holds a 3.0 file to the schema itself, its
  copy (`LexiconSchemaText`) held equal to the file by a test, and once the
  shape holds, checks what a schema cannot say: an id once in its entry at
  every level, no sense deeper than eight levels (`LampLexiconOutline`,
  which the reader stops at too), text that is not only space, and each
  annotation's `text` the stretch its code-point offsets mark, scalar for
  scalar. The two key faults are errors in 3.0. Any other version whose
  major is 3 or more is refused, as a commentary version this build does
  not know is. A 2.x file's nested senses are read and not checked, and
  the inspector warns once that they are 3.0's. Every 2.1 sense field is
  kept at every level, `references` among them; the modules session
  checked that its seven lexicons' annotations use only the five fields
  3.0 keeps. Codex found five faults in the first cut, each now held by a
  test: offsets past an Int wrapped to a negative start and trapped the
  inspector's slice (they are read exactly now); an annotation's `data`
  was the open 2.1 one (3.0's is closed, `refs` too); a key ending in a
  newline passed `^[!-~]+$`, whose `$` matches before a final newline in
  the evaluator's regular expressions (the key is said as no character
  outside printable ASCII); a major version past an Int was read as 2.x
  (compared as digits now); and the example's `lexiconId` opened nothing.
  A second round found five more, each held by a test: a version with a
  newline around it was read as 2.x (`3.0` is matched exactly, and any
  other version 3 is refused past its spaces and newlines); two sense ids
  differing only in an accent's form were taken for one (they are compared
  byte for byte, `LampExactID`); underline, which no lexicon reader draws,
  passed as a 3.0 style (3.0 names bold and italic alone); a 3.0
  `scripture` annotation's list of passages in `data.refs`, which the
  schema gives for "7:21, 28", opened nothing (a lexicon's annotations
  read the list, each passage once, a commentary's as before); and
  `lexiconId` was read before an annotation's own `strongs` or `key`.

- **`lexiconId` opens the entry it names.** The lexicon schema has always
  named another entry of the same lexicon by `data.lexiconId`, and core's
  link reader looked only at `strongs` and `key`. It reads `lexiconId`
  last, after every other key an annotation gives, in every version, so a
  2.x lexicon's `lexicon-ref` annotations become entry links where they
  carry one and no other key.

The rest of the decision lands with the plan's last item: the record
accepted.

## Rejected

- **Skipping every headword dictionary in the exact-key read.** That read is
  also the only way to open an entry by its key: the Mac opens a search hit
  and follows an entry link by it, and the agent looks words up by it.
  Skipped, none of them would open an article.
- **Lexicon offsets in Characters.** Approved first, on core's word that the
  compiler counted Characters. It did not: core's style reader and the phone
  count code points, and all 379,431 of BDB's annotations equal their
  code-point slice. Only core's link-text fallback counted Characters.

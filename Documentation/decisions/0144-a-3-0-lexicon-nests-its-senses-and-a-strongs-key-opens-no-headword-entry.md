# 0144. A 3.0 lexicon nests its senses, and a Strong's key opens no headword entry

Status: Proposed, 2026-12-03. `../LexiconNestedSensesPlan.md`, planned by
Fable and approved by the owner. Item 1 (a Strong's key opens no headword
entry) is held by `LampDictionaryHeadwordTests`, item 2 (the key checks) by
`LampDictionaryKeyCheckTests`, item 3 (one count) by
`LampDictionaryAnnotationOffsetTests`.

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

The rest of the decision lands with the plan's later items: nested senses
in 3.0, each with the text its source prints at its own level; a summary and a popover from top-level senses; and
the inspector's key checks.

## Rejected

- **Skipping every headword dictionary in the exact-key read.** That read is
  also the only way to open an entry by its key: the Mac opens a search hit
  and follows an entry link by it, and the agent looks words up by it.
  Skipped, none of them would open an article.
- **Lexicon offsets in Characters.** Approved first, on core's word that the
  compiler counted Characters. It did not: core's style reader and the phone
  count code points, and all 379,431 of BDB's annotations equal their
  code-point slice. Only core's link-text fallback counted Characters.

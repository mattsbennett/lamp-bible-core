# Lexicon 3.0: nested senses — plan

Status: **Done in core** (items 1–7, 2026-12-03). Planned by Fable, its
load-bearing claims checked against the code before work began. Record 0144.
Both apps' hand-offs are done (2026-12-04); the modules repository's is
under way.

Asked for by the modules session for BDB, whose source marks its outline,
and approved by the owner on 2026-12-03 in place of a new module kind for
article dictionaries. Article bodies (the book block model, for DNTB) are
3.1, later, and not in this plan.

## Owner decisions (2026-12-03)

- No new module kind. A lexicon carries nested senses in 3.0 and article
  blocks in 3.1.
- Each sense keeps the text its source prints at its own level. The builder
  makes no summaries and no copy for older readers.
- A summary and a popover read top-level senses.
- **Offsets count code points** throughout the tree. Approved first as
  Characters, on core's word, which was wrong: core's style reader and the
  phone count code points, and all 379,431 of BDB's annotations measure so.
  Only core's link-text fallback counted Characters.
- **Headword separation by key shape:** a key that reads as a Strong's
  number never answers from a headword dictionary; any other key does.
  Rejected: skipping headword dictionaries in every exact-key read, which
  would stop the Mac opening a search hit or an entry link, and the agent's
  lookups.

## Facts checked

- The tree lives in `senses_json`: no SQL change, no compiled-schema change,
  no phone landing table.
- The phone's `DictionarySense` reads fixed keys, so `senses` and `label`
  are ignored by an un-updated phone, which shows top-level text only.
- Core walks every nested value for scripture and entry links today, so a
  child sense's links show as its parent's.
- An installed lexicon keeps its key type in `module_metadata.key_type`;
  the bundle keeps it in `lexicons.key_type`, which some test bundles lack.
- `LampStrongsKey.typedKey` lives in LampCore, which LampModuleKit cannot
  import; the inspector needs it.
- Bundled lexicons are written by the modules repository's bundler, not by
  core's compiler, so core's 3.0 gate sees BDB only if the modules build
  runs `lamp-module inspect`.
- Neither the Lean model nor `Verification/coverage.json` covers lexicon
  parsing or the compiled schema.

## The 3.0 sense

- `senses` children, the same definition as an entry's list, in print order.
- `label`: the printed mark ("1.", "a.", "Qal"), optional, not repeated in
  the text.
- `id`: a required string, unique in the entry across the tree.
- A sense holds text (`definition`, `shortDefinition` or `gloss`) or
  children.
- `partOfSpeech`, `gloss`, `usage` are strings; `definition`,
  `shortDefinition`, `derivation` a string or one annotated text.
- An annotation is closed to `type`, `start`, `end`, `text` (required) and
  `data`, its offsets code points, its `text` equal to its slice.
- Depth at most 8. Keys ASCII without spaces. `keyType` and `language`
  required.
- "3.0" is closed; any other version 3 or above is refused; anything else is
  read as now.

## Order

1. A Strong's key opens no headword entry (the read side), in core's
   exact-key read, for installed and bundled dictionaries.
2. Key checks in the inspector, as warnings in 2.x: a Strong's-shaped key in
   a headword dictionary, and two keys equal under NOCASE. `typedKey` moves
   to LampModuleKit.
3. One count for a lexicon annotation: code points in the link-text
   fallback.
4. The tree in the model: `LampDictionarySense` gains `id`, `label` and
   `children`, each sense's links its own level's; `outline` for drawing.
5. Search, unified search's snippet and filter, and the agent read every
   level.
6. Schema 3.0 and its gate, the example file and the schema README.
7. Record 0144 written to the domain-modeling bar (0153).

## Hand-offs

Where each stands, as of 2026-12-04:

- **Phone:** done (iOS b379f0e).
- **Mac:** done. The outline drew first. Each annotation is now one tap
  target, placed by where core says its words are (Mac a706e802, on core
  529b11fb). Core's part: every lexicon link, to a passage
  (`LampScriptureLink`) or to an entry (`LampDictionaryLink`), names the
  field its annotation sits in and where its words fall in that field's shown text,
  counted in Unicode scalars. A passage link also says which annotation
  gave it. A link core cannot place has no range, and a reader finds it by
  its words.
- **Modules:** under way. A CC0 BDB is converted to a 3.0 lexicon in
  lamp-bible-modules, a private repository (1af88fa, 75ba3c9); it enters
  the bundle now that both apps read the tree.

What each was asked to do:

- **Phone:** skip a headword dictionary in `userDictionaryEntries` by the
  same key rule; decode `label` and `senses`, a bad child dropped alone;
  count children's text in the blank-entry check; draw labels by depth;
  search text over every level; stop guessing a key type from a first key.
- **Mac:** draw the outline with labels where it numbers senses itself;
  give each passage of a lexicon annotation's list (`data.refs`, several
  `scriptureLinks` sharing one label) its own tap, where today the label
  opens only the first.
- **Modules:** keep gloss and part of speech on the first top-level sense;
  run `lamp-module inspect` on each lexicon; walk every level for
  `search_text`; bundle a nested BDB only after both apps read the tree.

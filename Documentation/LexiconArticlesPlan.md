# Lexicon 3.1: article entries — plan

Status: **planned and approved** (owner, 2026-12-06). Planned by Fable; its
load-bearing claims were checked against the code before this was written.
Nothing is implemented; C1 is next.

A lexicon gains article entries: a headword entry whose body is a run of
blocks (headings, paragraphs, lists, tables, figures, cross-references, a
byline), not senses. The Dictionary of New Testament Background (DNTB, the
owner's personal copy) is the first source; ISBE is a later second, so the
shape is not DNTB's alone.

## Owner decisions (2026-12-03, record 0144)

- No new module kind: a lexicon carries nested senses in 3.0 and article
  blocks in 3.1.
- A key that reads as a Strong's number never answers from a headword
  dictionary; any other key does. Strong's lookup is untouched.
- Offsets count code points. Each entry keeps the text its source prints;
  the builder makes no summaries and no copy for older readers.
- DNTB is restricted: never bundled or committed. Codex reviews DNTB code
  with synthetic fixtures, which is all a code review needs; the modules
  repository's asterisk ledger, which holds a few source words per form, is
  not sent.

## Owner decisions (2026-12-06)

1. **Lamp's own agent reads articles** as it reads any installed module,
   under the existing allow-list (`Sources/LampCore/Agent/LampAgentAccessPolicy.swift:6-7`):
   the owner's own copy, read for the owner, is personal use. C8 is not held.
2. **Superscripts** get a new `superscript` block annotation type, as
   `smallcaps` is one (the types are closed: `LampCommentaryBlocks.swift:270`).
3. **Printed list numbers** ("1.2.") become a list item `label`, the printed
   mark taken out of the text as a 3.0 sense's is (a block list item is
   `content` and `children` only: `LampBookModels.swift:241-257`).
4. **Run-in headings** are drawn on their own line, and a quotation's depth is
   dropped; the words are kept and the block model is unchanged for them.
5. **Phone timing:** no 3.1 file goes into the sync folder before a phone with
   P2 is installed; otherwise that phone keeps headwords without bodies until
   the file changes.
6. **Scripture references** ship as plain text in the first module (the DNTB
   model has none: the Scripture Index's links are counted, not followed);
   X2 links them next.

## The shape

- **Storage.** The entry stays in `dictionary_entries` (slug in `key`,
  headword in `lemma`, `senses_json` NULL, which is already allowed:
  `Sources/LampModuleKit/LampModuleCompiledSchema.swift:172-177`). The body
  goes in a sibling `dictionary_articles(id, module_id, key, title, division,
  order_index, blocks_json, search_text)` with an FTS table, modelled on
  `commentary_front_matter` (`Sources/LampModuleKit/CommentaryModuleCompiler.swift:208`).
  Block ids are unique per entry. `blocks` and `division` join the compiler's
  `standardFields` (`Sources/LampModuleKit/DictionaryModuleCompiler.swift:231-236`),
  or the whole article is copied into `metadata_json` too.
- **Why not the entry row.** The Mac text-searches the active dictionaries on
  every Strong's lookup (Mac `StudyInspectorView.swift:2460-2464`), and the
  phone keeps its own FTS over `lemma` and `search_text`: article words there
  would be scanned on every tap, and an older reader would find articles by
  words it cannot show.
- **Gate.** The JSON gate (`ModuleJSONInspector.swift:67, 155-160`) admits 3.0
  and 3.1; the schema gains a closed 3.1 branch with the book's block
  definitions copied and held equal by a test, as commentary 2.3's are.
  Bodies are checked by `LampCommentaryBlocks.body(…, olderReaders: false)`,
  whose hard-coded `"commentary"` (`:181`) becomes a parameter.
- **Older readers** read a compiled 3.1 module with articles absent: no
  reader checks a compiled module's version (`LampPortableModuleInspector.swift:204-213`
  reads only id and type). The Mac installs the file whole and shows the
  article once updated; the phone copies only `dictionary_entries`
  (iOS `ModuleSyncManager.swift:902-906`) and re-reads a module only when its
  file hash changes.
- **Links.** A cross-reference is a `link` annotation with
  `data.target = {kind: "dictionary", entry, anchor?}`, which the DNTB model
  already writes. The entry is found by key within the module, the anchor by
  `LampBlockAnchor`. Tables are `table` blocks, a captioned one a figure;
  figures name `media`, drawn by caption until C6.
- **Search.** Article words only in `dictionary_articles`, searched as front
  matter is (`Sources/LampCore/LampModuleSearch.swift:358-407`); a hit is a
  `.dictionary` result opened by the exact-key read.
- **Strong's.** Unchanged: `dictionaryEntries(keys:)` drops Strong's-shaped
  keys for a headword dictionary (`Sources/LampCore/LampLibrary.swift:1978-2001`);
  the article read goes by (module, key) under the same rule.

## Items

Core first; each lands green.

- **C1. A link names a lexicon entry.** `LampLinkTarget` gains `entry` and
  `Destination.dictionaryEntry(entry:anchor:)`, opened only in a dictionary
  (`containingKind == "dictionary"`), so no existing module reads
  differently; `entry` joins the empty and NUL checks (`LampLinkTarget.swift:103, 108`)
  and the commentary and book branches require it absent.
  `LampApplicationLink` gains `.dictionaryEntry(moduleID:key:anchor:)` and the
  `lampbible://dictionary?module=&entry=[&anchor=]` route. The open book and
  translation schemas' `linkTarget` refuse `entry`. Tests: the new case in
  `LinkTargetSchemaTests`' matrix, and a `LampApplicationLinkTests` table
  (entry with and without anchor and module; entry beside any other address
  opens nothing; empty or NUL entry opens nothing; URL and target agree,
  including keys holding `&`, `=`, `+`, `%`). `LampWritingImport.linkProblem`
  stops calling such a link unopenable. An older reader leaves the link inert.
- **C2.** The block-model additions decisions 2–3 settle (`superscript`, a
  list item `label`): model, book schema and resolver.
- **C3.** The 3.1 format: schema branch, gate, compiler, compiled-schema
  entries, example file, `Schemas/README.md`; `LexiconSchemaTests` refuses
  3.2 where it refused 3.1; the decision record and GLOSSARY.
- **C4.** Reader: an article by (module, key) with its media; a browse list
  by division and print order without bodies; links to entry and anchor.
- **C5.** Search: article hits in dictionary and unified search.
- **C6.** Media: a dictionary media sync kind and a third
  `LampBookMediaFiles.Kind`. The only item touching `Verification/`
  (`coverage.json:544-556`); one commit agreed with both apps.
- **C7.** Links into a lexicon from a book or commentary.
- **C8.** The agent reads an article, sectioned under
  `maximumItemCharacters`.
- **Phone.** P1: the new link case (`ModuleTextLink.swift:61-76` is
  exhaustive). P2: landing, copy, delete and FTS for `dictionary_articles`,
  with C3, before any 3.1 file syncs. P3: the article reader, reusing
  `BookContentBlockView`.
- **Mac.** M1: the new link case (`ReaderSupport.swift:1065-1091`). M2: the
  article view from the book block views, browse, links, and headword
  dictionaries in the pane's typed search, which today asks only the default
  Greek and Hebrew lexicons.
- **Modules.** X1: emit 3.1 from the DNTB source model through core's
  builder, output under the ignored `outputs/`, only after P2, M2 and P3.
  X2: scripture references, checked against the printed index. X3: ISBE.

## Records and glossary

One record with C3: the article in a table beside the entries; an older
reader shows the headword alone; article words stay out of the entry's
search text; a link names an entry by key. GLOSSARY: add **Article**, widen **Block**;
**Outline** already means an entry's senses, so DNTB's printed heading list
needs another word.

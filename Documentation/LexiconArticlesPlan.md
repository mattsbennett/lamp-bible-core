# Lexicon 3.1: article entries — plan

Status: **planned and approved** (owner, 2026-12-06). Planned by Fable; its
load-bearing claims were checked against the code before this was written.
C1 to C5, C7, C8, M2, P2 and P3 are done. C6 is next.

A lexicon gains article entries: a headword entry whose body is a run of
blocks (headings, paragraphs, lists, tables, figures, cross-references, a
byline), not senses. The Dictionary of New Testament Background (DNTB, the
owner's personal copy) is the source; its bodies are the book's blocks, so
the shape is not DNTB's alone.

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

## Owner decisions (2026-12-12)

- ISBE is dropped.
- Once 3.1 is done, the CWSD lexicons are re-assessed and their parsing
  improved (X3).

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
  every Strong's lookup (Mac `StudyInspectorView.swift:2499-2503`), and the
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
- **Search.** Article words stay in `dictionary_articles`. An article hit
  replaces an entry hit with the same module and key. It opens by its
  `place` through `resolveDictionaryLink` on Mac or `LampDictionaryReader.resolve`
  on the phone. A Strong's lookup skips articles.
- **Strong's.** Unchanged: `dictionaryEntries(keys:)` drops Strong's-shaped
  keys for a headword dictionary (`Sources/LampCore/LampLibrary.swift:1985-2008`);
  the article read goes by (module, key) under the same rule.

## Items

Core first; each lands green.

- **C1. Done.** A link target names a dictionary's entry (`entry`, opened
  only in a dictionary until C7), and `lampbible://dictionary?module=&entry=`
  reads as `LampApplicationLink.dictionaryEntry`; both apps read it as a link
  they cannot open yet (M1, P1 done with it). Link targets compare their ids by
  bytes; the link enum's own equality is a recorded limit
  (`LampApplicationLink`'s header).
- **C2. Done.** A block text may hold `superscript` (`bookSuperscript` when
  resolved; a plain type too, as every block type is), and a list item a
  printed `label`, which neither app draws yet (M2, P3).
- **C3. Done** (record 0158). A 3.1 entry holds `senses`, `blocks` (the
  book's, closed, as `article*` definitions) or both, an article a `lemma` and
  optionally a `division`; its link target adds `{kind: "dictionary", entry}`.
  Every compiled dictionary has `dictionary_articles` and its FTS, empty before
  3.1. The inspector refuses notes and media in an article (C6 lifts the media
  refusal and adds a `media` list to 3.1) and warns of links to a missing
  entry or anchor; entry keys match without case, anchors by bytes.
- **C4. Done.** `LampDictionaryReader` has `article`, `articles` (a page of
  summaries by division and print order, with a cursor) and `resolve`;
  `LampLibrary` has `dictionaryArticle`, `dictionaryArticles` and
  `resolveDictionaryLink`. Media is empty until C6. Limits: 4 MiB per blocks
  or senses JSON, 16 KiB per metadata string or lookup id, 200 browse rows a
  page. `resolve` reads `id`, `transliteration` and `pronunciation` from
  `dictionary_entries`, columns every dictionary producer wrote. A link to
  an entry resolves even if the dictionary has no article tables.
- **C5. Done.** M2 and P3 pass `includesDictionaryArticles: true` and branch
  on `opensDictionaryArticle` before opening a dictionary hit by `entryKey`.
- **C6.** Media: a dictionary media sync kind (`DictionaryMedia/<module>/<file>`)
  and a third `LampBookMediaFiles.Kind`, the commentary half of
  `LampBookMediaFiles` parameterised by kind rather than copied; a 3.1 `media`
  list, and `dictionary_articles.media_json` per article. The only item
  touching `Verification/`: the prose at `coverage.json` for
  `LampSyncLocalFiles.swift` and `LampSyncLocalDeletion.swift`, and two rows in
  `SyncModelConformanceTests`; the Lean model needs no change (a lexicon's
  picture is already `FileClass.media`). The phone's sync switches are
  exhaustive, so core and the phone land together; the Mac needs only its view.
- **C7. Done.** A book or commentary links to an entry with a `link`
  annotation whose `data.target` is `{ kind: "dictionary", module, entry, anchor? }`.
- **C8. Done.** The agent's `read_dictionary_article` (Mac MCP tool) serves an
  article in parts, each reply at most `min(policy.maximumItemCharacters,
  30_000)` UTF-16 units, with an opaque cursor; agent search includes article
  hits, and a dictionary entry says whether it has an article.
- **Phone.** P1: done with C1. P2: done; the phone lands, copies, deletes and
  indexes `dictionary_articles`. P3: done; the article sheet, browse, links,
  search hits, and labels and superscripts in the book renderer. It opens
  articles only from the user's database (the bundle holds none).
- **Mac.** M1: done with C1. M2: done; the article view in the study pane,
  browse, links, search hits, and labels and superscripts in both renderers.
  Typed search asks every visible dictionary for articles and the defaults for
  entries; a headword dictionary with senses only answers once picked.
- **Modules.** X1: emit 3.1 from the DNTB source model through core's
  builder, output under the ignored `outputs/`, only after P2, M2 and P3.
  X2: scripture references, checked against the printed index. X3: after
  3.1, re-assess the CWSD lexicons (`wsd_hebrew`, `wsd_greek`) and improve
  their parsing. Their source is a flat Accordance RTF copy-out (one indent
  for the whole file), so entry boundaries, outline levels and Strong's
  references are inferred from the printed text; a structured EPUB would help
  if its markup is semantic, so a store sample's markup is checked first.

## Records and glossary

One record with C3: the article in a table beside the entries; an older
reader shows the headword alone; article words stay out of the entry's
search text; a link names an entry by key. GLOSSARY: add **Article**, widen **Block**;
**Outline** already means an entry's senses, so DNTB's printed heading list
needs another word.

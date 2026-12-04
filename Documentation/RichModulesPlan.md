# Rich commentary and translation modules — plan

Status: **Done in core and both apps (2026-12-01); the schema signed off
by the owner on 2026-11-26.** What core still owes is under "Open
follow-ups".
Revised once (below) for the owner's decisions and the converter's
measurements. Steps 1 to 8 of the commentary track's order of work are done
in core (step 5 and 6a on 2026-11-28, step 6 on 2026-11-29, steps 7 and 8 on
2026-11-30, step 7 with both apps). What the apps and the converter still
have to do is under "Hand-off", and what core still owes under "Open
follow-ups". The translation track is done in core too (2026-11-30, 0090).
Planned 2026-11-26 (Fable), every load-bearing claim checked
against the code before this was written (see "Verified").

The JSON fragments here are drafts of shape. The schema files written in
steps 3 and 4 are the specification, and are reviewed when written.

Two tracks, one shared piece:

- **Commentary track** (record 0029): pictures, tables, lists, small caps and
  internal links in commentary notes, and where a study Bible's articles,
  standalone charts and maps live.
- **Translation track** (record 0090; 0030 and 0032, each named for it in
  turn, were taken first): poetry lines within a verse, in-text
  cross-references, inline styles in translation footnotes, heading kinds.
  Done in core; the apps' part is listed under "Translation track".
- **Shared:** the inline set (`italic`, `bold`, `smallcaps`, `scripture`,
  `link`) and the link address, `linkTarget`. Nothing else.

The request came from a study Bible converted for the owner's personal use;
the format is generic and names no publisher.

## The split

| Content | Home | Why |
|---|---|---|
| Verse and range notes, outline headings, inline maps and charts | Commentary series | Keyed to verses |
| Verse-keyed article paragraphs | A second commentary series | Keyed to verses |
| Book introductions | Commentary front matter (owner, D1) | See "Revision 1" |
| Articles, standalone objects (a second copy of the 220 printed both ways, owner D3), front matter, lists of charts and maps | Book module | Read as pages; blocks, pictures, search and sync exist |
| Reading plan | Plan module | Exists |
| Concordance | Out of scope | The apps search the verse text |

**Links cross modules; content does not.** A reader never opens a second
module to draw the first.

Rejected homes for articles: a commentary unit type with book 0 (`book` and
`sv` are `NOT NULL`; the phone reads an unknown unit type as a verse; search
titles a hit from `sv`; the Mac groups by start verse); a separate table
(invisible to old readers but needs a new search path, compiled-schema entry,
phone landing table and article browser).

## One block model

Core's book model (`LampBookContentBlock`, `LampBookAnnotatedText`,
`LampBookTextResolver`, `LampBookTableLayout`) is already drawn by both apps'
book readers. Commentary uses none of it today: the phone has its own model
and `CommentaryRenderer`, and the Mac draws plain strings. Commentary adopts
the book model. It needs:

- block `id`, `role`, `title`, `subtitle`, `notes`, `legend`; row `label`;
  cell `align` and `label`;
- annotation `smallcaps`, and `data.target` on `link` and `scripture`;
- the resolver to accept commentary spellings (`bold`/`italic` as types);
- `LampBookTableLayout` to honour `rowSpan`, decoded and never used today.

`smallcaps` is a new annotation type, not an `emphasis` style: both old
readers draw an unknown emphasis style as italic. It covers the capitals as
written ("ORD" in "LORD"), so text, offsets and search do not move. The
translation keeps its semantic `divine-name` for verse text.

## Link address

```json
"linkTarget": {
  "type": "object",
  "description": "A place in an installed module, by kind and declared ID. Never a stored row ID.",
  "properties": {
    "kind":    { "type": "string", "enum": ["commentary", "book"] },
    "module":  { "type": "string", "minLength": 1 },
    "sv":      { "$ref": "#/definitions/verseRef" },
    "ev":      { "$ref": "#/definitions/verseRef" },
    "suffix":  { "type": "string" },
    "section": { "type": "string", "minLength": 1 },
    "book":    { "type": "integer", "minimum": 1, "maximum": 66 },
    "unit":    { "type": "string", "minLength": 1 },
    "anchor":  { "type": "string", "minLength": 1 }
  },
  "oneOf": [
    { "description": "A commentary passage",
      "required": ["sv"], "not": { "anyOf": [ { "required": ["section"] }, { "required": ["book"] } ] },
      "properties": { "kind": { "const": "commentary" } } },
    { "description": "A commentary volume's front matter",
      "required": ["book", "section"],
      "not": { "anyOf": [ { "required": ["sv"] }, { "required": ["ev"] }, { "required": ["suffix"] }, { "required": ["unit"] } ] },
      "properties": { "kind": { "const": "commentary" } } },
    { "description": "A book section",
      "required": ["kind", "section"],
      "not": { "anyOf": [ { "required": ["sv"] }, { "required": ["book"] }, { "required": ["unit"] } ] },
      "properties": { "kind": { "const": "book" } } }
  ]
}
```

Exactly one route per target (found by Codex): a passage, a volume's front
matter, or a book section; `book`, `unit` and the front-matter form are
described under Revision 1. An omitted `kind` means this module's, so a
target inside a book module with only `section` is a book section.

- `kind` is required with `module`; both omitted means this module.
- A note is found by passage (`sv`, `ev`, `suffix`), never by row ID: unit IDs
  embed the build's order index and the phone prefixes them on import.
- A note-to-note link is a `scripture` annotation that also carries
  `data.target`: an old reader opens the passage, a new one opens the note.
- URLs: `lampbible://commentary?module=&sv=[&ev=][&suffix=][&unit=][&anchor=]` (new);
  `lampbible://book?module=&section=[&anchor=]` (one new parameter).
- A verse link's numbering (settled in step 6, 0074): a link that names a
  translation (`?translation=X`) gives its reference in X's own numbering
  and opens in X unmapped; one that names none, as a commentary passage
  names none, is in English numbering and opens through
  `LampVersification.readerOpens` in the reading translation.

## Commentary 2.3

- `meta.schemaVersion` gains `"2.3"`; a top-level `media` array of the book
  schema's `mediaReference`.
- `verseCommentary.blocks`, `pericope.blocks`, `section.blocks`: the body in
  full, in reading order — the **one** ordered body of a 2.3 unit. A unit
  gives `blocks` or the body it gives today (`commentary`, or a 2.2
  source-tracked pericope's `content`), never both: the inspector refuses
  both together, since no rule could say where a figure falls between two
  paragraphs split across two arrays. A source-tracked pericope is
  different: each of its `content` entries carries its own `sv`/`ev` and
  becomes a row of its own (`CommentaryModuleCompiler.swift:368-388`), so
  its rich body goes on the **entry**, as `content[].blocks` beside the
  entry's range, never on the pericope — mapped onto one pericope array the
  entries' lookup points would be lost. Found by Codex.
- Stored: `commentary_units.blocks_json` (NULL when `commentary_json` is the
  whole body) and `commentary_books.media_json`. No new table, no index change.
- `commentary_json` keeps a **projection** written by the compiler, so old
  readers show text. It is **one** annotated-text object, as today — the
  blocks' text joined with blank lines and each annotation's offsets rebased
  into the joined text — never an array: an older phone decodes
  `commentary_json` as one `AnnotatedText` and shows a blank note for anything
  else (found by Codex). Step 4's tests hold a multi-block note's projection
  to that. Paragraphs keep only 2.2 annotation types; a list as a
  line per item; a table as a line per row; a picture as its caption; a
  figure as its title, subtitle, caption, each child and its notes
  (Revision 1 moved a table's or picture's title and notes onto the
  figure; on a bare table or picture no reader draws them, and a 2.3
  unit giving them there is refused, commit 5).
- `search_text` is built from the projection, so it covers list items, table
  cells, picture captions, and a figure's title, subtitle, caption, children
  and notes. Alt text is left out: not on screen.
- Apps detect the shape by column, as they already do for `footnotes_text`.
  The new columns are `mayBeAbsent`/`mayBeNull` in `LampModuleCompiledSchema`
  and are **not** added to the import check.
- Discontinuous ranges: the hull in `sv`/`ev`, the printed range as title.
- Each unit is filed by its own `sv`'s chapter, not the `chapters[]` entry it
  sits in.

## Media

- Metadata only in the module (`media_json`); files never inside the `.lamp`.
  Amended by 0149: a `.lamp` being shared may carry them in `module_media`,
  which an import places and drops; one in a library or on the server never
  does.
- Server: `CommentaryMedia/<module>/<path>`, a new media kind beside
  `BookMedia`; uploaded only where absent, never listed. Book media cannot be
  reused as it stands: it refuses any ID another kind of module holds.
- A series is one module, so its volumes share one media folder. Series
  compilation refuses two volumes naming one `filename` for different
  media, or one media `id` for different files, rather than let
  upload-only-where-absent keep whichever came first (found by Codex).
- Mac: `Media/Commentaries/<module>/`, a reserved name (built in step 6).
- Phone: its session chooses; today's cache is one folder per ID across kinds.
  Settled in step 7: `CommentaryMediaCache/<module>/`, beside that cache
  (see step 7, and 0075).
- No web addresses: an `http(s)` filename is refused, so reading a personal
  module fetches nothing.
- A personal module is listed `restricted` in the modules repo's
  `CONTENT_RIGHTS.json`, so no release bundle can include it.
- The new kind touches `LampSyncFileKind`, `kind(of:)`, the format-3 guard,
  `LampSyncLocalDeletion`, and the `deleteTarget`/`filePlanAction`
  conformance tables in `Verification/`, in one commit agreed with both apps.

## Translation track

Done in core (record 0090, Accepted), the stack landed on 2026-11-30 as
a09b96e..2accb83, with both apps' halves of commit 2 the same day (Mac
297f852d..d55e7dac; iOS 61197b6..8c5663d and 8c5663d..11b474d):

1. beb8168: today's translation import pinned (`TranslationCompiledShapeTests`).
2. 63e804b: offsets count code points. The collector counts Characters
   inside and converts once, where a verse leaves it; `LampVerseOffsets`
   gives both apps the conversions and the grapheme rule.
3. 7a4afe2: poetry lines, `poetry.lines: [{ offset, indent, stanzaBreak? }]`
   in `poetry_json` (no SQL change). Text stays joined by single spaces, so
   search and Strong's offsets do not move. Read by `LampVersePoetry.lines`,
   kept only where `LampVerseLines.usable` keeps them, laid out by
   `LampVerseLayout`.
4. 47bc619 (4a) and 86ba816 (4b), on main with the phone's v47 migration:
   `headings.kind` (`section`, `division`, `superscription`, `acrostic`,
   `speaker`, `note`; `level` stays) and `verses.cross_references_json`
   (`[{ label?, offset, refs: [{ sv, ev? }], text? }]`, not footnotes, or old
   apps would draw every letter as a footnote marker), each nullable, stored
   and read.
5. e76655b: the import gives each heading its kind; a verse a source numbers
   0 stays verse 0.
6. 91c859b: the import reads USFM `\x` and OSIS cross-reference notes,
   passages only where they read exactly, text always; `LampVerseLayout.runs`
   places a verse's footnote and cross-reference markers in its runs.
   Then 435fa9e, `LampVerseApparatus.decode`, for an app without a library,
   and bfe595e, a footnote no mark names marked at the verse's end.
7. 5037eac: footnotes take the shared inline set (`italic`, `bold`,
   `smallcaps`, `scripture`, `link`), read by `LampTranslationNoteText`.
8. 0b4b975: the import reads USFM and OSIS note styles into them.
9. The docs, the schema README's translation section and
   `Schemas/translation_example.json`, and 0090 to Accepted.

Nothing new went in a verse's `annotations_json`: the phone decodes it as a
closed enum, and one unknown type blanks every tag on the verse.

Left for the apps, and now done by both (the phone's under "Hand-off";
the Mac's in 0098, 0101, 0107 and 0118):

- **Mac:** footnote marks by code point (`LampVerseOffsets`), landing the
  same day as commit 2; draw `poetry.lines` through `LampVerseLayout.runs`;
  heading kinds; footnote and cross-reference markers from the runs, with a
  cross-reference's link and popover (its printed text, one row per
  passage); styled notes through `resolvedContent`.
- **Phone:** its tags by code point are done and held to land the same day
  as commit 2. Left: the footnote and cross-reference markers, wired
  through `LampVerseApparatus.decode` and `LampVerseLayout.runs`, with an
  apparatus attribute that offsets skip; styled notes in the note sheet.
- **Both:** a footnote's marker is a numeral in the order markers stand in
  the verse, a cross-reference's its label, or † where it has none; a
  reader setting hides cross-reference markers (the owner's decision).
- **The modules repository** (private): the bundler names its columns, so
  it adds `headings.kind` and `verses.cross_references_json`; converters
  write a cross-reference's printed `text` wherever the source prints one.

Follow-ups in core are listed in 0090: reference styles the import does not
yet read (Brenton's, LSG's, compact `link-href`, "4. Mose", OSIS in another
versification), styles left plain in notes, the book resolver's grapheme
rule, Strong's marks, the whole-number copies, and personal highlights at
verse 0.

## Order of work

Commentary first (the converter waits on it); the translation track's first
item shares nothing with it and can run alongside.

Commentary:

1. **Pin and record.** Pin today's compiled commentary rows; a failing test
   that a book table's cell text is searchable, fixed by adding `cells` to
   `JSONSupport.plainText`'s keys; a commentary carrying the two new columns
   still imports, reads and searches. Draft record 0029.
2. Shared block and annotation model, `rowSpan`, the link route.
3. Commentary 2.3 in the compiler: schema, inspector checks, projection,
   columns, chapter-by-own-verse.
4. Series compilation in core (owner decision 5).
5. Core readers return blocks, media, and resolve links.
6. The media kind, with the Lean tables, agreed with both apps.
7. Docs, record to Accepted, hand-off briefs for the apps.

Translation: poetry lines; heading kinds; cross-references and `\x`;
footnote styles (after commentary step 2); its record and docs. Done in core,
in that order after the offsets: see "Translation track".

## Owner decisions

Decided:

- **D1** Introductions live in **commentary front matter** (against the
  first plan's book-module recommendation).
- **D3** Objects printed both inline and standalone are stored **twice**:
  in the note, and in the book module for a browsable gallery.
- **D5** Series compilation moves **into core**.
- **D10** Psalm superscriptions are **headings with a kind**. Narrowed by
  the owner on 2026-11-29 (0090): `superscription` only where the source
  gives titles as headings; a title given as verse text stays verse 0.

Defaults kept until the owner says otherwise: D2 a second commentary series
for verse-keyed article paragraphs; D4 concordance out; D6 a new
`CommentaryMedia/` folder; D7 hull plus printed title.

- **D8** Only current phone builds (from iOS 22b59eb, 2026-11-08) need read
  a new module. So footnote `smallcaps` and `link` go in the footnote's own
  `annotations`; no `marks` array.
- **D9** Step 1 may land before the schema is signed off.

## Revision 1 (2026-11-26)

Supersedes the first plan where they differ.

**Figures.** A printed object is a container block:

```json
"figure": {
  "properties": {
    "type":     { "const": "figure" },
    "id":       { "type": "string", "minLength": 1 },
    "role":     { "type": "string", "description": "Not interpreted, e.g. map, chart" },
    "title":    { "$ref": "#/definitions/textValue" },
    "subtitle": { "$ref": "#/definitions/textValue", "description": "e.g. an era or date" },
    "caption":  { "$ref": "#/definitions/annotatedText",
                  "description": "The figure's one caption, over all its images" },
    "children": { "type": "array", "items": { "$ref": "#/definitions/figureChild" },
                  "description": "image, paragraph, list, table, heading, in printed order; never a figure" },
    "notes":    { "type": "array", "items": { "$ref": "#/definitions/annotatedText" } }
  },
  "required": ["type", "children"]
}
```

`figureChild` is `contentBlock` with `type` limited to `image`,
`paragraph`, `list`, `table` and `heading`, so a figure inside a figure fails
validation rather than only its description (found by Codex).

Title, subtitle, caption and notes move off `image` and `table` onto the
figure; several images are consecutive `image` children carrying only alt
text, and a figure's caption is never copied into them. Title is optional
(eight objects have none). A figure of several titled parts — up to five,
each with its own table or image — marks each later part with a `heading`
child (the book schema's existing block, `level` and `content`), which keeps
"never a figure inside a figure". Measured by the converter against every
object's child order. Old readers see one
projection — title, subtitle, caption, each child, notes — in a commentary's
`commentary_json`, and in a book in the stored figure's `content`, which both
book readers draw for an unknown block type (iOS `BookModuleView.swift:1439-1444`,
the Mac's book reader). An old book reader shows a figure's
words but not its pictures; accepted. (`plainText`'s keys were to gain
`cells`, `subtitle` and `notes`; step 3's walk, `LampBookDrawnText`, read
books instead, and `plainText` no longer reads them.)

**Front matter.** `frontMatter.sections: [frontMatterSection]`, each
`{ id, title, blocks, sections }`. Stored in a new table, one row per section,
with its own FTS index, shaped like `book_sections`:

```sql
CREATE TABLE commentary_front_matter (
    id TEXT PRIMARY KEY, module_id TEXT NOT NULL, book_number INTEGER NOT NULL,
    section_id TEXT NOT NULL, parent_id TEXT, title TEXT NOT NULL,
    depth INTEGER NOT NULL, order_index INTEGER NOT NULL,
    blocks_json TEXT NOT NULL, search_text TEXT NOT NULL DEFAULT ''
);
```

A `section_id` is unique within its book, nested sections included — a
search hit and a link both name a section by `{book, section}` — and the
compiler refuses a duplicate (found by Codex).

Not rows in `commentary_units` (an old phone lists units across the module
and would show them; `sv` is `NOT NULL`), and not blocks in
`front_matter_json` (no index, and a hit could not land on a section). A new
table is invisible to old readers. `LampModuleTableShape` gains a way to say
a whole table may be absent. Search gains a front-matter query; a result
gains an optional link target. `linkTarget` gains `book`
(`{ book, section, anchor? }` in a commentary target), and the URL
`lampbible://commentary?module=&book=&section=[&anchor=]`.

**A link to one of two units on the same passage.** A section and a
pericope, or an outline heading and a note, may share `sv`, `ev` and
`suffix`, so a passage alone does not name one unit (found by Codex,
reviewing step 1). `linkTarget` gains `unit`, valid only with `sv`: the
declared id of a section or pericope starting at `sv`.

- With `unit`: the row with that declared id and that `sv` (and `ev` if
  given); the lowest `order_index` if several.
- Without: the row whose passage is exactly the target's, a verse unit before
  a pericope before a section.
- Nothing matches: the passage itself, as an old reader opens it.
- `anchor` is only ever a block inside the unit found **or a row below it**:
  a source-tracked pericope's entries are rows of their own, each holding
  its own blocks, so an anchor is looked for in the found row, then its
  descendants in order (found by Codex). Block ids are unique within a
  volume, so the search is unambiguous.

Stored as `commentary_units.declared_id` (nullable; NULL for a verse note),
written in step 4 for every section and pericope that gives an id — today
both writers drop it (`CommentaryModuleCompiler.swift:261`, `:291`). The 2.3
inspector refuses two verse notes in a volume on one (`sv`, `ev`, `suffix`),
and two units at one `sv` with one declared id. Rejected: `anchor` naming a
unit as well as a block (a block inside a section could no longer be named,
and section ids such as `I` recur across chapters); a unit type plus level
(fragile, and the type is the compiler's choice, not the author's); an id on
every unit (16,000 ids restating their passage, and no link into an existing
commentary).

**From the phone's review** (lamp-bible-ios-e4, against iOS 315a281):

- The phone's `CompiledModuleLandingTests` fails for any table or column
  `LampModuleCompiledSchema` declares that the phone has no landing or
  `notKept` reason for — `mayBeAbsent` does not help. So the commit that
  declares `blocks_json`, `media_json`, `declared_id` or
  `commentary_front_matter` is a **cross-repo landing**: the phone session is
  told the exact shape before it is pushed and lands its migration the same
  day.
- The phone copies rows into its own tables and keeps its own FTS. The shape
  names the index too: `commentary_front_matter_fts (title, search_text)`,
  external-content on `commentary_front_matter`, `content_rowid='rowid'`, as
  `commentary_units_fts` is; search finds it by table presence.
- Front matter's `parent_id` names a row `id`, which the phone renames per
  module on import as it does for units. A link never names a row `id`: a
  front-matter target is `{ book, section: section_id, anchor? }`, a unit
  target a passage, `unit` and `anchor`.
- `CommentaryMedia` refuses an ID another kind holds, as book media does; the
  phone takes an item list from `media_json` in `LampSyncReferencedMedia`'s
  form, with the same safe-path check, into `ModuleMediaCache/<module>/`.
  (Changed for step 7: into `CommentaryMediaCache/<module>/`, a folder only
  commentaries use; see step 7.)

**From the converter's run of today's tools.** Today's inspector calls a
commentary declaring `schemaVersion` 2.3 valid, and today's compiler ignores
`blocks`, so a note written only as blocks compiles to an empty unit. The 2.3
work begins by refusing a commentary version core does not support.

**Gallery copy.** The book module declares its own `media` and keeps its own
files under `BookMedia/<book>/`; no reference into the commentary's media
(every book-media rule is keyed on the owning book, and removing the
commentary would blank the gallery). The converter uses the same relative
path and the same figure `id` in both modules. The 220 pictures upload twice,
and a search for a chart's words finds it in both modules.

**Order of work, commentary track** (replaces the first plan's):

1. Pin and record: golden compiled rows (including `front_matter_json`);
   tolerance of the new columns and the new table; the book table-cell
   search test as a known issue; record 0029 drafted. No behaviour change.
   (First planned with a fix — `cells` added to `plainText`'s keys — that
   was itself the defect: it made the index a second reading of a table
   beside `LampBookTableLayout`, and four Codex rounds each found another
   place they disagreed. Taken back out; see step 3.)
2. **Done.** Series compilation in core with no format change:
   `LampModuleCompiler.compileSeries`, and `lamp-module build-series
   <series.json> <volumes folder> [output.lamp]`, each listed volume read
   from `<volume id>.json`, in canonical order. Held row by row to
   `commentary_series_to_sqlite.py` on a two-volume series (one
   source-tracked): every table, column and row matched but three, each the
   Python port having fallen behind core's builder, and each core's now —
   verse and chapter-introduction IDs (no reader stores a unit's ID), a
   pericope's own `commentary` (not in the schema; no volume in the modules
   repository uses it), and search text joined with spaces rather than
   newlines (the index reads both the same). Pinned in
   `CommentarySeriesCompilerTests`. Then held to it on real data: NIC from
   today's sources, 57 volumes and 86,333 units, matched in every column but
   search-text whitespace; XRef and TSKe build as well. A series' `volumes`
   entries name the files only when they give an `id` (the converter's);
   otherwise the list describes the printed volumes, as the schema says, and
   every commentary volume in the folder and its subfolders is built, as the
   Python built them — NIC lists Hamilton's Genesis as two volumes in one
   file. Volumes are read one at a time; the peak is producing the `.lamp`
   itself (1 GB for NIC's 375 MB database, compressed and verified), as for
   any large module. The manifest is checked in one pass before it chooses
   anything (`seriesManifestIssues`), and a volume's issues carry its file's
   name, its warnings reaching the build's result: four review rounds had
   each found another field read as absent when malformed. The refusal of
   an unsupported commentary
   `schemaVersion` landed here rather than in step 4: with a series command,
   a 2.3 volume could otherwise have been built and lost its blocks.
2a. **Done.** Bound the table layout, its own commit before step 3: saturating
   `column + span`, a capped column count (a named constant, at least twice
   the widest real table: 64, measured against the widest of 691 bundled
   tables, 24 columns, and the study Bible's 364, 13 columns, none with a
   span past its table's last column), a cell
   at or past the cap left out, `columnWeights` bounded too. The inspector
   warns about an over-wide table and the compile goes on, as the
   repository settled for IDs (`LampModuleCompiler.swift:96-110`): a refusal
   at compile time turns a module that works on one device into one that
   works on neither. Today a wide enough span traps any reader that opens
   the section.
3. **One walk over decoded blocks** — done, as `LampBookDrawnText`, for
   book search; the projections in steps 4 and 5 use it too (lands with the strict table checks in
   `awordInABookTableIsSearchable`, replacing its known issue: the phrase in
   the reader's column order, every shown cell present, the full-text match)
   for a section's drawn text, in reading
   order, as the readers draw it (`LampPortableBookJSON.decodeArray`, then by
   type; a table's rows through `LampBookTableLayout.placements`). The book
   compiler's search text, the commentary projection and the figure
   projection all use it; `plainText` stays for annotated text and footnote
   lists. Media metadata is not indexed (the readers disagree: the Mac falls
   back to a picture's `alt`, the phone to its media caption). Then the
   shared model — **done**:
   `LampBookContentBlock` reads `id`, `role`, `title`, `subtitle`,
   `children`, `notes` and `legend`, a row and a cell their `label` and a
   cell its `align`, each field read on its own so a malformed one is absent
   rather than the loss of the block; `LampLinkTarget` with one destination
   per target, read in the kind of module it is in; the resolver's
   `smallcaps`, `bold`, `italic` and link targets; `book_schema.json`'s
   `figure`, `figureChild`, `linkTarget` and `legendEntry`. Search takes a
   figure as today's readers draw it, its `content`;
   `LampBookDrawnText.figureText` gives its own words for the projections
   steps 4 and 5 write into that `content`. A link's target and a scripture
   annotation's note are two attributes, `bookLinkTarget` beside `link` and
   `bookScriptureTarget` beside `bookScripture`, each pair set and cleared
   together: one attribute for both, three reviews in turn found an overlap
   that paired one annotation's target with another's address or passage.
   The resolver judges a target in the kind of module the text is in
   (`containingKind`, a book's by default), and one naming no place there is
   no target. `rowSpan`: `LampBookTableLayout.grid` lays a table's rows
   out together, each first alone by `placements(of:columnCount:)`; a cell
   reaches down over the gaps and blank cells below it (nothing but their
   place: no words, every field but column and spans at its default; judged
   whole, since two reviews in turn found a listed check missing a drawn
   field), as one covered slot per row, and stops above any other cell and
   at the table's end. So a span never hides what a cell holds, and every
   cell with words is where the row alone puts it — search and the section
   index stay on the per-row walk. The bundled books hold 151 such cells in 36 tables,
   the study Bible 73 in 22; one bundled cell stops above words, and the
   inspector warns of a span cut short. Readers draw it in step 6 (both lay
   tables out with SwiftUI `Grid`, which spans no rows). The link routes:
   `LampApplicationLink` reads `lampbible://commentary` as
   `.commentaryPassage` or `.commentaryFrontMatter`, and `.book` gains
   `anchor`, by the rules a target is read by — the route builds a
   `LampLinkTarget` and asks it for its destination, so a URL and a target
   cannot disagree; a link written wrong opens nothing. A commentary link,
   and a book link with an anchor, is read as the target it writes: its
   parameters are the target's fields, read as from JSON — exactly, not
   trimmed; one given empty (but `suffix`), undecodable, without a value,
   or twice differently is wrong, not absent or the first — and the target
   says where it goes, its module named; a value given twice is the same
   only byte for byte. A book link without an anchor is read as it always
   was (a module, a section, both, or neither for the shelf, one given
   empty or with no value as none), but never beside a commentary's
   selector. Both read the query as written and decode it themselves: a
   name or value that does not decode is wrong, where Foundation's reading
   made it no name or no value. A writing import checks a note's passage as
   it checks a verse link's. (It did so on the links it captured, until
   step 6a took them from the reader. A walk of the Markdown parser's links
   was tried for three reviews and taken back out: it was a third reading,
   neither the capture nor the reader's, and lost a footnote continuation's
   verse link the capture caught.) Three reviews in turn
   found a route reading its own way; a test now gives the same fields as
   a URL and as a target, of both kinds, and expects the same place. No book link was
   written anywhere before `placeURL`, so the book route lost nothing by
   no longer trimming.
   `init?(target:containingKind:containingModuleID:)` turns a resolved
   target into the link, and `placeURL` writes a place back out, percent-
   encoding `&`, `=` and `+`, which `URLComponents.queryItems` leaves in a
   value, and only when the URL reads back as the same link. Both apps switch over the enum exhaustively, so each lands its
   switch with it; until step 6 the phone opens a note's passage. The
   planned list:
   figure, row and cell additions, `smallcaps`, `link` and its
   target, resolver cases, `rowSpan`, the link forms.
4. Commentary 2.3 in the compiler, volume and series (an unsupported
   `schemaVersion` is refused already, from step 2; 2.3 joins the supported
   set here). Last, declare the shape, landed with the phone's migration. Requirements found reviewing step 1, for the schema
   files and the compiler written here:
   - `linkTarget`'s schema and the compiler's check of a link against the
     module it is in agree: a same-module `{ section }` inside a book is a
     book section; `module` without `kind` is refused.
   - The projection carries `footnote_refs` as well as `annotations`,
     rebased into the joined text; for a source-tracked entry given
     `blocks`, the cited notes are collected from the blocks' own
     `footnote_refs` and attached to that entry's row, as they are from its
     `content` today (`CommentaryModuleCompiler.swift:308-324`, `:371-375`). Units without a source order are ordered by `sv`, an
   outline heading before a note at the same `sv`: today a chapter's
   sections, pericopae and verses are written array by array, so a section
   at 1:20 is ordered before the note on 1:2. A source-tracked commentary
   keeps its printed order, which may return to an earlier passage
   (`compilesSourceOrderedCommentaryBlocksAndScopedNotes`; found by Codex).
   **Step 4 as commits** (planned 2026-11-27, after step 3; each lands
   green, the version gate opening last). "Last, declare the shape" cannot
   stand as worded: `LampModuleCompiledSchemaTests` holds the compiled
   columns equal to the declared ones, so a column is created, written and
   declared in one commit; and the phone builds against core's tree
   (`../lamp-bible-core`), so that commit is the same-day landing. Commits
   5–7 therefore build in memory, tested on `CommentaryUnitBuilder` and the
   internal `compileCommentary(root:databaseURL:moduleID:)`.
   1. **One walk gives a block's words with their annotations.**
      `LampBookDrawnText.lines(of:figures:)` — the only switch over a
      block's type — and `projection(of:figures:keeping:)`, the one
      annotated text a 2.3 unit's `commentary_json` holds (blocks by
      `"\n\n"`, lines by `"\n"`, cells by a named whitespace); annotations
      kept and clipped by the resolver's own bounds, factored out of
      `LampBookTextResolver` so `resolve` calls them too. Held by a
      differential: resolving the projection equals resolving each piece,
      joined.
      The projection is what a current phone shows of a 2.3 unit until
      step 6's readers draw its blocks (D8): a row's columns joined by
      `│`, a break in a cell or list item a space. Text cannot show every
      table unambiguously — a cell holding `│` reads as two; a row starting
      in Hebrew takes a right-to-left base where its paragraph's direction
      is natural, and its columns read right to left (the marks either side
      of `│` hold the bar, not the row) — and no more is asked of it: eleven
      reviews of commit 1 found one more such edge each, and further ones
      belong to step 6.
   2. **The link check reads a block's texts through the walk**, in the
      module's kind (`warnAboutDeadLinks` hard-codes a book's today).
   3. **A 2.3 block is one the model reads whole**: decode, encode, and
      report each key the author wrote that the model did not carry, by
      path, never value. (The book model has no annotation `id`,
      `implicit`, `lexiconId`, `transliteration`, `expansion`, which
      commentary annotations carry and the phone reads.)
   4. **One writer for a commentary's rows**, volume and series (two DDLs
      and two INSERTs today); no behaviour change.
   5. **A 2.3 unit's body is its blocks**, in memory: `blocksJSON`,
      `declaredID`, and the builder's own findings — both bodies, unread
      fields, a text no reader draws, duplicate block ids, dead links, table
      warnings — which the inspector takes rather than walking again.
      Ten review rounds kept finding one more case of two things carried
      over from 2.2, so each is now a rule with no precedence (replanned
      2026-11-27):
      - **Rule A, a 2.3 row's notes.** A 2.3 volume defines notes only in
        its top-level `footnotes`, each with a string `id`, unique, and a
        `content` the phone can read; `footnotes` anywhere under
        `/chapters`, and `footnoteIds`, are refused where written. A row
        carries exactly the definitions of the notes cited by the texts
        written to its own columns — by a marker's `id`, a footnote span's
        `id` or its `data.footnoteId` — each once, in order of first
        citation. Nothing is inherited, no scope outranks another, and the
        source-tracked placement pass does not run for 2.3. A note cited
        and not defined is refused at the citing unit; one defined and
        cited by no row is refused at `/footnotes/N` (owner, 2026-11-27).
        2.2 is built as it was. (The NIC volumes already define every note
        at volume level, ids unique; 9,190 of their notes are cited by no
        unit, which a move to 2.3 would have to mark or drop.)
      - **Rule B, the form an older reader takes.** B1, every 2.3 text
        written to a unit column or a carried note's `content`: additive
        only — a `scripture` or `crossref` given only `refs` gains the
        first as `sv`/`ev`; a footnote span given `data.footnoteId` gains it
        as `id` — and refused where it would blank the phone (`text` not a
        string, a `footnote_refs` entry without a string `id` and an integer
        `offset`). B2, only the older reader's own copy of a blocks body,
        whose original is in `blocks_json`: the types it knows, no
        underline, a point page written as its label by an offset map, and
        markers at one offset written in reverse for the phone's insertion
        by descending offset; then B1. Recorded edges: two markers at one
        place in a blocks body carry their notes in the reverse of their
        reading order, since the citations are read from that reversed
        copy (none in the NIC data; the cost is the order of a row's note
        list); a footnote span whose words a later scripture, cross-reference,
        Strong's or footnote span covers whole opens that span on an old
        phone, whose
        renderer lets the later tap replace the earlier, not the note (rare,
        the note still on its row; step 6's readers end it); a plain 2.3 text
        shows an old phone a point page as nothing and tied markers
        reversed, as a 2.2 text does (none in the NIC data); the newer
        reader, which keeps written order, reads that column too; and a
        link the dead-link warning does not know is dead. That warning is
        advisory, never a refusal, and covers what can be judged without
        the versification: a target the resolver will not follow, a span
        over no words (by the phone's bounds in a plain text, the clipped
        ones in a block), a passage naming none, ending before it starts or
        outside a Bible book's chapter, and a web link with no address, none
        a URL can be made of, or no scheme. A well-formed address naming
        nothing — `https:///guide`, John 999:1 — opens nothing, unwarned. It
        stays: a chapter's last verse is the versification's to say (step
        6), every review round from 25 to 35 found one more such case, and
        each is an author's slip the reader survives. And an annotation
        offset past 2³¹ is refused in a block too, where the projection
        would have clipped it: no text is that long, the author is told
        where, and one rule for every text keeps the phone's encoded-span
        reading, which adds to offsets, from overflowing.
      Held by a model of the older phone in the tests — its decode and open
      rules — over every place a note can be cited, in every form.
   6. **A 2.3 unit is filed and ordered by its own verse** — 2.3 only, so no
      2.2 volume reorders or renumbers. Each row is filed under its own
      verse's chapter and keeps its parent by `parent_id`; `order_index` is
      then one numbering of the whole volume, as a reader lists a chapter:
      filed chapter, its introduction first, verse, heading before passage
      before note, then the order given — the stored columns and nothing
      else, held by a property test over generated volumes. Numbered
      beneath its section, a subsection starting in a later chapter (1,194
      in the study Bible) came before every note of its own chapter (found
      by Codex). So a 2.3 section or pericope placed by verse gives its
      `sv`, and `content` entries belong to a source-tracked volume alone:
      every rule that guessed an unplaced unit's place from its parent left
      the guess unstored, where a reader looks a unit up by its `sv`, or put
      one more child above its parent, five review rounds running. Replaced
      on the planner's advice, with the owner's agreement (2026-11-28); the
      study Bible has no section without `sv` and no pericope. Recorded
      edges: a section inside its previous sibling's range at one printed
      level (4 in the study Bible) has that sibling's later children listed
      after its heading, since a reader lists by verse, and their
      `parent_id` still names the sibling; a note printed before an earlier
      verse's (1 in the study Bible's other series, Gen 44:33 before 44:29)
      is listed in verse order. A unit placed by verse starts no earlier
      than the one it is written under, as every subsection in the study
      Bible does: listed by verse, one starting earlier came before its
      parent, and each of three review rounds found a reader's outline
      misled by it (found by Codex). Recorded edge: two sibling sections at
      one verse, the first holding a unit at that verse, are listed
      heading, heading, unit, and an app panel folding adjacent headings
      (iOS `ToolPanelView.commentaryItems`, Mac `CommentaryPiece.pieces`)
      shows them as one outline trail — none in the study Bible, whose
      siblings never share a verse and which has no pericopae; the apps'
      readers check `parent_id` before folding (step 6); two verse notes on one passage, and
      two units at one `sv` with one declared id, refused. And **each unit
      read whole**, as a block is: a field a 2.3 chapter, section, pericope,
      verse or entry gives that the builder does not read is refused where
      written. Reviewing commit 5 found one such field after another —
      `verses` beside entries, a chapter's `introduction` or `blocks` in a
      source-tracked volume, a chapter's `blocks` in any — each refused by
      name; a check of the whole unit ends the class. Each unit's `sv` and
      `ev`, where given, a whole verse number at its own path: an entry's
      fractional `sv` was truncated and taken as its own verse, a string one
      passed over for its passage's (found reviewing commit 5). A 2.3
      conversion of a source-tracked volume drops a split heading's
      `remainder` and `textEnd`, which the builder cannot tell from a
      paragraph's only copy (found by Codex). One verse note on a passage
      means a `verses` note: a source-tracked entry's rows on one verse are
      paragraphs of one printed note, and a passage link opens the lowest
      `order_index`, where that note begins.
   7. **Front matter and media, planned as rows**, in memory: `section_id`
      unique within its book; media read whole, its filename one plain
      name — ASCII letters, digits, `.`, `_` and `-`, not starting with `.`,
      255 bytes at most, in no folder — and its id the same, after review
      rounds each found one more name a looser rule let through
      (`safeRelativeMediaPath` keeps `https:/host/…`; a `/` before a
      combining mark; `PATH_MAX`; a file where another's folder is; one
      folder spelled two ways; `é` and `e\u{301}` one id to a reader); the
      study Bible's 314 names, bare and the longest 61 bytes, keep to it;
      a series refusing one id or filename given two ways. A front-matter
      section has no notes column, so a citation in its blocks is refused
      (Rule A). A 2.3 volume's front matter is its `sections` alone: the
      2.2 fields (a preface, introduction, bibliography, content entries)
      are refused, not kept in `front_matter_json`, after four review
      rounds each found one more way they could hide the rest, cite a note
      nothing defines, or name a picture nothing draws; the study Bible
      gives none. A picture or sound over no words is warned of with the
      dead links — not so: a media annotation at a point is the schema's
      inline form, drawn by its id, and the warning called a working
      picture dead (found by Codex). Recorded edge: an older phone's copy
      of a blocks body drops a point media annotation, as it drops any span
      over no words; the blocks keep it for the newer reader. Recorded edges
      (review round 22): with a book number no reader can use, or no
      `meta.type`, an inspection tells some faults of the notes, front
      matter or media only once the first is fixed — rare, and each is told
      in turn; and a block's media are read from blocks decoded a second
      time, twice the decoding for no change in how it grows.
   8. **Store a commentary's blocks, media and front matter** — the
      cross-repo landing, 2.3 still refused: `media_json`, `blocks_json`,
      `declared_id`, `commentary_front_matter` and its FTS, in volume and
      series (the series' tables without `module_id`, as its others are). A
      2.3 volume's `front_matter_json` is NULL, its front matter being its
      sections' rows; a front-matter row's `id` is
      `<module>:<book>:front:<section_id>`, as agreed with the phone. A 2.2
      volume gains the columns as NULL and the table empty.
   9. **Hold a schema's `linkTarget` to the target's own rule**, by a
      matrix through a small draft-07 evaluator in the tests: the book
      schema admits `sv` 2000001, which `destination(in:)` refuses.
   10. **Read commentary 2.3**: the schema, a synthetic rich example, the
       gate, README, a decision record (0062). Planned by Fable: one
       `commentary_schema.json` switched on `schemaVersion` (then, in 2.3,
       on `extraction.sourceTracked`); the book's block family copied under
       `block…` names, closed, and held equal to the book's but for three
       named differences (`bold` and `italic` as block annotation types, as
       the study Bible writes 34,000 of them and the resolver draws them;
       media named plainly; the commentary's own `linkTarget`, an omitted
       kind being a commentary); the schema stating kinds, closed key lists,
       requirements, exclusions and ranges, and the README naming what only
       the builder judges; a differential holding that what the schema
       admits the builder accepts, over generated mutants of
       `commentary_rich_example.json` and a source-tracked twin.
       Revised after eight Codex rounds each found one more field the
       builder took and the schema refused (back to Fable): the inspector
       holds a 2.3 volume to the schema itself, through the evaluator moved
       into `LampModuleKit` and the schema embedded there, and builds only
       what it admits; the differential holds both directions. Left for a
       follow-up (10b): removing the builder's hand-written read-whole
       checks, inert behind the gate. Recorded edges: a number Foundation's
       parser has already rounded (`1.0000000000000001` read as 1) is
       judged as it was read, since telling it apart would take a JSON
       parser of Lamp's own, so such a fractional offset is stored as the
       whole number nearest it; provenance objects (`source`,
       `classification`) stay open, set aside as no reader shows them; a
       block's layout options (`listType` and its like) are the book's,
       read on any block, so one on a block that does not draw it is kept
       and unused, its words still shown; the schema bounds no integer by
       what the builder can hold (a `year` of 10^20), which the builder
       refuses, so nothing is lost, only told later; a 2.3 commentary that
       declares another `meta.type` (`notes`) is built as that kind, not
       held to the commentary schema, as any file is built as the kind it
       declares; `inspect` names a volume giving both `name` and `title` by
       its `name`, where the build shows its `title`; a verse number past
       what an `Int` holds in a non-link annotation's `data` (an `abbrev`
       with `sv` 10^20) passes, and an older phone skips that annotation;
       the evaluator would trap on a schema giving a length limit near
       `Int.max`, which only its own embedded schema could, and that one's
       limits are small. The review loop closed at round 15 with these.
   **Step 4 is done** (2026-11-28): commits 1–10 on main, the phone's
   migration landed with commit 8.
   Step 4 does not unblock a book module's figures: a figure's `content`,
   which today's book readers and search read, is step 5's projection.
5. Book compiler: figure projection, search keys. Planned by Fable, in
   three commits. "Search keys" was the first plan's: `cells`, `subtitle`
   and `notes` added to `plainText`'s keys, which step 3's walk replaced. A
   section's search text is its stored content as drawn.
   1. **Write a book figure's words into its stored content** (decision
      0068): `LampBookStoredContent`, called by the compiler and the
      inspector; `figureText` removed. **Done** (8e69210). The converter
      built ESVSB-Library on it: 0 warnings, 320 of 322 figures stored with
      a `content` (the other 2 are pictures alone), every annotation kept,
      and every figure title and caption found in search.
   2. Tell an author what a figure's projection leaves out: warnings, from
      `LampBookUnread.paths` and the undrawn-field check, which moves out
      of `LampCommentaryBlocks` into `LampBookDrawnText` so both kinds share
      it. Figures only: a table's `caption` outside a figure, which the
      converter writes 67 of and no reader draws, is not step 5's. Recorded
      edge: a figure inside a figure is told of at its parent's `children`,
      as `LampBookUnread` names a list that loses an entry.
   3. Read a section's plain text by the walk: `LampBookSection.content`
      (LampCore), which agents and the Mac's filter of a book's sections
      read, read every string the JSON held: a list gave "bullet", a
      picture its media id, a figure its role. Now
      `LampModuleText.bookSectionText` gives its blocks' words as today's
      readers draw them; content no block of which decodes reads as
      before, as the Mac then shows it. The Markdown export, which read
      the same field, now reads the stored JSON key by key itself, as it
      always did. Rebuilt from the blocks, three review rounds each found
      it writing a section otherwise than a reader shows it: a table's
      rows run together, an author's lines split, a figure's own stored
      text lost, a sparse row's columns closed up. Follow-up, its own
      change: a Markdown export built from the blocks, holding every case
      a reader draws, rows by their columns included.
   **Step 5 is done** (2026-11-28), in these three commits. The phone and
   the Mac land nothing: no column, table or version changes.
   The Python bundler copies `content_json` and `search_text` per section
   from a book core built, and refuses a book with a figure until then.
6a. **Before step 6, its own commit and review:** a writing import checks
   the links the reader draws, by asking the reader (decision 0073).
   Planned by Fable, in two commits, the second taken out:
   1. `LampProse.links(in:)` lists every run's `link` in the blocks
      `LampProse.blocks(content, options: .writing)` gives, and the import
      checks those `URL`s, filtered by `LampApplicationLink.isLampLink`,
      each once by its bytes, in reading order. The `](lampbible://…)`
      capture is gone. Held by `LampWritingImportLinkTests`: a
      differential over link forms and places (the links checked are the
      links drawn in the stored text, and the errors theirs), and pins
      beside a frozen copy of the capture. A link before `sv` written
      `&amp;`, and a `)` in a value, now pass, as a reader opens them;
      titled, angle, auto- and reference-style links, and `lampbible:/`
      with one slash, are now checked; `%2` passes, as the reader holds it
      repaired to `%252`.
   2. Check the links in a writing's footnotes field too, which the
      Markdown import moves a trailing `---` or `### Footnotes` section
      into. Built and taken out after three review rounds, each finding
      another way it judged links no reader draws: the field read as its own
      document, its definitions resolving references; a label defined more
      than once, which the Mac reads by its first definition and the phone
      by its last; a legacy `- **1:**` entry the import keeps; an HTML
      comment in one note hiding the next. The readers do not read the
      field one way, so there was no reader to ask. Follow-up, its own
      change: the apps read the field one way, through core, and the import
      checks that reading. Until then the field is unchecked, as before.
   **Step 6a is done** (2026-11-28), with `LampProse` reading a footnote's
   definition as the page does.
   The question is narrowed, not ended: the phone's writing view is the
   TipTap page (markdown-it in a web view, `DevotionalView.swift`
   `tiptapWebView`), not `LampProse`, and so is the Mac's reading page; the
   phone's `DevotionalBlockRenderer` only holds `LampbibleURL`, which
   calls the core route. The seam left is core's reader against the editor
   page, held app-side by the page's WebKit check. Recorded edges: an
   inline `<a href>`, `^[x](…)` and a Markdown link inside an HTML block
   are links on some reader and characters in `LampProse`, so unchecked;
   a destination `URL(string:)` cannot build, a link with no text and
   `![x](lampbible://…)` are drawn as no link, so no longer refused.
   Review found `LampProse` reading a footnote's definition as one document
   where the editor page (`definitionHTML`) reads it a line at a time as
   inline text, in two rounds: a note opening with a fence was code here,
   and a link split over two lines a link here. `LampProse` now reads a note
   as the page does, in its own commit before 6a's second, and finds a
   definition after up to three spaces, as the page does. Recorded edge: a
   footnote's continuation that opens a fence (`>` then three backticks)
   is still a fence to `LampProse`'s pre-pass, so a definition after it is
   read as code there and as a note on the page; its link is unchecked.
   The loop closed at review round 4 with three more of the pre-pass's
   corners recorded, each a link unchecked or a definition lost, never a
   writing refused that a reader opens: a fence opened inside a quote and
   never closed stays open past the quote, so a definition after it is
   missed; a definition indented by a tab after a blank line is taken for
   indented code; and `  [^a b]: …`, a label with a space, which Lamp's
   footnote grammar refuses, is taken for a note where Markdown read it as
   a link's definition.
6. Core readers: blocks, media, front matter, front-matter search, link
   resolution. A 2.3 row is filed by its own verse, so its parent may be in
   another chapter (step 4, commit 6): a reader's outline above a note
   (`LampCommentaryOutline.sections(above:)`) fetches an ancestor missing
   from the chapter's rows by `parent_id`, without adding it to the page;
   and `LampCommentaryOutline.isHeading` judges a row a heading by whether
   it has children anywhere in the volume, not among the chapter's rows,
   or a passage whose only child is in a later chapter is read as a heading
   over unrelated notes (both found by Codex). The apps' commentary panels
   fold adjacent title-only rows into an outline trail only where one is
   the other's ancestor by `parent_id` (found by Codex, step 4 commit 6). The resolver reads a footnote span's note by
   `data.footnoteId` only; a plain 2.3 text may give it as the span's
   `id` (Rule A), which the newer reader must read too. Link resolution takes over what both apps do for a
   `.commentaryPassage` until then, so the rule has one copy: a verse-0
   reference (a psalm's title, `sv` 19003000) opens verse 1, since
   translations keep the title as a heading over verse 1 (iOS
   `DevotionalBlockRenderer`, Mac `LampDeepLink.init(url:)`, each with a
   test of 19003000 → 19003001, landed with 3d). Two things both copies get
   wrong, for the core rule to get right (found by Codex on the Mac): the
   fallback to verse 1 only where the translation has no verse-0 row (ESV
   keeps a psalm's title as one, which the fallback skips); and the
   passage mapped to the active translation's numbering: with Brenton
   selected, a note on the English Psalm 51:1 opens Brenton's 50:3, which is
   the original's 51:3, after the two verses of its title. Both copies
   opened Brenton's 51:1, the English 52:0, another psalm.
   **Step 6 is done** (2026-11-29), its record 0074, planned by Fable in
   seven commits and built in this order: 6.3 aaa3d77, a footnote span's
   `id` read as its note; 6.2 9c8d06b, a stored unit's parts, and its
   LampCore half e058c39, a unit drawn from its row; 6.5 7861651, a
   commentary's pictures found on the device; 6.1 37d7d5f, a page read once
   with its ancestors, and the shared outline; 6.4 9d6c8e1, front matter
   and media read; 6.7a e194675 and d501347, a passage opened in the
   reading translation; 6.7b 8dae4ad, a link resolved to one row and its
   anchor, ids compared by bytes; 6.6 6873188, front-matter search where
   asked, and a hit's `place`. With them: 1820e7a (a book's section index
   reads a figure by its parts, and its citations from the resolver's own
   output), 5216ea7 (the library's
   front-matter and media reads, and a unit's `footnoteNumbers`), ea6a8a8
   and 07a4201 (`verseLabel`), 26e13b5 (one rule for whether a block
   draws, `LampBookDrawnText.draws(_:)`), 3711bc7 (every untitled row
   labelled by its verses, and `LampLibrary.resolveCommentaryLink`),
   789cf12 and 7daa065 (a resolved row's passage, read exactly), afe4d5b
   (a blank title labelled by its verses), and d48d565 (a passage named in
   another numbering). Where the built code departs from the text above:
   - **Printed order.** Both panels draw a page's rows in its stored order,
     `order_index` (owner, 2026-11-29), and `rows(of:)` takes the units in
     that order, once over the whole list. Core has no display-order sort,
     which 0082 had proposed for the Mac.
   - **No sibling folds.** Step 4 commit 6 recorded two sibling sections at
     one verse folding as an edge. The built rule folds no siblings
     anywhere, which the owner chose on 2026-11-29: 919 of NIC's 1,057
     adjacent title-only pairs are siblings, and each is now two rows. A
     row also opens with the sections it starts inside that the list
     lacks (`Row.opening`), once each, by unit id.
   - **A row's label and its notes' numbers are core's.**
     `LampCommentaryUnit.verseLabel` gives the line at the head of a row:
     its title, or else its verses, for a unit of any kind (owner,
     2026-11-29: NIC's untitled pericopes left 120 of Mark 1's 144 rows
     unlabelled when only verse notes were labelled, the phone's rule).
     A title of only spaces or line breaks is no title.
     The static `verseLabel(title:unitType:startReference:endReference:suffix:)`
     gives the same label to a reader holding a stored row. The Mac took
     it in place of its run headings. `footnoteNumbers` numbers a unit's
     notes from 1 in stored order. Neither was planned; each app had its
     own.
   - **The library wraps the readers.** The readers take a GRDB
     `Database`, as Fable planned them. For the Mac, which holds none, `LampLibrary`
     gives the same answers: `commentaryPages`,
     `commentaryFrontMatterBooks`, `commentaryFrontMatterSections`,
     `commentaryFrontMatterSection`, `commentaryMedia` and
     `resolveCommentaryLink`, the last resolving in the commentary the link
     names.
   - **A passage opens by
     `LampVersification.readerOpens(_:through:from:in:holds:)`**, not
     `opens`: a verse is real only where the scheme's data says so,
     counterparts share a key, a range keeps its end only where it is one
     run in the translation, and a verse 0 the source numbering doesn't
     title is its chapter's head, opening where the chapter's first verse
     does (the Septuagint's 1 Samuel 18:0 at 18:6). `from` is the
     numbering the passage is named in, English by default.
   - **The resolver** ranks a chapter's introduction after a section when
     several units share a passage, and gives a unit's row its passage,
     `LinkedRow.startReference` and `endReference` (nil for front matter),
     so a reader opens it without reading a page. A front-matter link whose section the
     module lacks opens nothing, since no passage stands in for it. A
     search hit carries `place` only where that link opens the hit's own
     row.
   - **Media** on the phone are in whatever folders the phone hands in;
     step 7 settles them (below).
   Recorded edges, the open follow-ups among them, are in 0074.
7. `CommentaryMedia/` kind with the Lean tables, agreed with both apps
   **before any file is written under it**. The Mac's engine keys folder
   listings by name and every synced kind needs explicit membership, or a
   deletion resurrects and a stray copy not named for its ID shadows the real
   one (lamp-bible-macos-bd, via the converter's session). The converter
   uploads nothing under `CommentaryMedia/` or `BookMedia/` for the study
   Bible until the kind is agreed.
   **Step 7 is done** (2026-11-30), its record 0075: core 7fe6ab2 (a
   picture already on the server named as the one sent) and 86773df (the
   kind), pushed the same day as the Mac's 7.2 (Mac f1e2a367..e5fb285d, record 0095) and the
   phone's 7.3 (iOS 930d787..7536042). No Lean definition changed: `SyncMerge`
   already had one media class, and `SyncModelConformanceTests` gained real
   `CommentaryMedia` paths in its `filePlanAction` and `deleteTarget`
   tables. As built:
   - **The path** is exactly `CommentaryMedia/<module>/<file>`, the module
     id and the file each one plain ASCII name by the filename rule, so
     every reader and file system takes one spelling of it. A commentary
     whose id is not such a name syncs no pictures, and says so. Never
     listed, uploaded only where absent, never deleted as a file.
   - **The homes**: `Media/Commentaries/<module>/` on the Mac, and
     `CommentaryMediaCache/<module>/` on the phone, beside
     `ModuleMediaCache` and not in it. In the cache every kind shares, a
     removed book's leftover pictures would be published as a same-id
     commentary's, and a folder inside it would be a book's too. Core
     builds both apps' folders. Revision 1's `ModuleMediaCache/<module>/`
     was not built.
   - **Ownership**: a folder is a commentary's only under its own spelling
     on disk, and each pass builds every commentary's folders against all
     the commentary ids it meets, installed or named by the server.
   - **Membership**: a picture arrives as a manifest member. The phone also
     fetches by name what a commentary's media names at install; the Mac
     does not. A picture sent before a failed bundle write is named by the
     next pass, but never over a member already named, a case alias, or
     another spelling's tombstone. Nothing is fetched by a name the server
     holds only under another spelling. A folder where a picture goes is
     reported and left, and a real failure beside it wins.
   - **The first copies** come from the Mac: the owner copies the
     converter's staged pictures folder into the Mac's
     `Media/Commentaries/<module>/`, since the converter writes neither the
     Mac's library nor the server.
   Recorded edges and follow-ups are in 0075.
8. Docs and hand-off. **Done** (2026-11-30): records 0074 and 0075, this
   plan and `../Schemas/README.md` brought up to the code, and the two
   sections below: where each app and the converter stand ("Hand-off"),
   and every follow-up core's commentary work left, grouped by area, each
   with the record that holds it ("Open follow-ups").

Follow-up for the modules repository, now step 5 is done: the Python bundler
walks `rows` and `cells` itself (`bundle_book_modules.py`, `extract_plain_text`),
in array order on any block, so a bundled book and the same book imported keep
different search text, and it stores a figure without the `content` core
writes. It should build a book through core (`lamp-module build`, as
`writer_agreement.py`'s `core_database()` already does) and copy each section's
`content_json` and `search_text` from that, and refuse a book holding a figure
until it does. No book is in the current bundle.

Done in lamp-bible-modules (a private repository) ebe4301 (2026-11-29). Both bundlers build each
book with `lamp-module build` and copy each section's `content_json` and
`search_text` from it byte for byte, rebuilding `book_sections_fts` from the
copied text. A book whose sections differ from core's by id, parent, type,
number, title, subtitle, depth or order is refused. Pinned to core b2edc12,
the release bundle is unchanged (f951ca78). Building through core needs
Python 3.11 or later (`sqlite3.Connection.deserialize`). Edges left on
purpose there:
- fractional numbers round-trip through Python floats, and no real book
  holds one;
- nesting past Foundation's JSON limit, or two books colliding on a section
  storage id, stops the run;
- an id whose `.lamp` name is over 255 UTF-8 bytes is skipped;
- a `LAMP_CORE_COMMIT` pinned before 8e69210 would copy figures without
  `content`;
- empty tags, footnotes or media are stored as `"[]"` where core stores
  NULL.

**Translation knock-on.** Footnotes now need `link` (a translation footnote
links to a book section). A phone build before iOS 22b59eb loses every
footnote on a verse at one unknown annotation type; by D8 those builds are not
served, so `smallcaps` and `link` go in the footnote's `annotations`.

## Hand-off

Where each reader stands, as of 2026-12-01: every item below is done, on
both tracks, on both apps.

**Both apps**: while reading on, the commentary panel asks for the English
chapters the reader's chapter covers,
`LampVersification.englishChapters(covering:of:in:)`, not the reader's
chapter number (0097); both read by it (the phone below, the Mac in M4). A row moves the reader by
`LampVersification.readerVerse(forEnglish:through:in:loaded:)`, among the
verses it has loaded, not by `readerOpens`, which stays for a tap on a link
(0097, corrected after the phone's Codex found three cases).

**Phone** (lamp-bible-ios):
- P2, a commentary unit's blocks drawn in the panel: done and installed.
- P3, front matter read and opened (the entry line and its links): done
  and installed.
- P4, links (the note sheet, landing on the row, navigation carrying its
  numbering): done and installed (iOS ..ca71115, for P2 to P4).
- Step 7's half, 7.3, landed with core's kind (iOS 930d787..7536042):
  pictures in `CommentaryMediaCache/<module>/`, fetched by name at install
  and arriving as manifest members.
- A unit's blocks draw their pictures (iOS 1ada1d8).
- The panel stands apart at a link (iOS 2deb3ac..61197b6) and reads the
  English chapters a reader's chapter covers (iOS 633126a..5696472), moving
  the reader from a row by core's `readerVerse` with `holds` (iOS
  c0f252a..42c782d, d75ee47); record 0097.
- The translation track on the phone (0090): tags by code point, poetry
  lines, markers and note sheets (iOS 61197b6..8c5663d, 8c5663d..11b474d),
  right-to-left markers isolated (iOS 11b474d..633126a), heading kinds
  and cross-references with v47 (iOS 2d0c6de..b28e63b).
- All the phone's rich-modules items are done, with 0108's two follow-ups
  (iOS 1ca792d): its front-matter outline is core's
  `LampCommentaryFrontMatterContents`, and its search finds front matter
  (`includesCommentaryFrontMatter`) and opens a hit at its place. Its
  Codex found front matter ranked after every tying unit; core gives it
  its own turns (119a2be, 0109).

**Mac** (lamp-bible-macos):
- M1, the book reader's figures, tables, small caps and links: done (0079).
- M2, the commentary pane: done. Core's rows (0082), printed order and
  each row labelled (0087), and its body (0099, Mac 7335a33b..e302f63a): a
  2.3 unit's prose drawn through `LampBookTextResolver`, its figures,
  tables, pictures and recordings hosting the book reader's views, its
  notes numbered by `footnoteNumbers`, `crossref` drawn as scripture by
  core.
  The owner checked its scrolling through long notes with pictures and
  tables (fine), and found a figure on screen at a chapter's open drawn
  only after a scroll: fixed by laying the viewport out again until each
  visible block's view is in (Mac bbc4d836, 0117).
- M3, front matter and its search: done (Mac 4f56b0de..0e7cf051, 0112).
  Front matter opens in the commentary pane with an entry line and a bar
  of Back, contents and previous/next, and returns to the reader on Back,
  another commentary or a verse chosen. It reads core's outline
  (`LampCommentaryFrontMatterContents`) and a page's stored `blocksJSON`
  (core 41253ed, 0108), with no copy of its own; its search passes
  `includesCommentaryFrontMatter: true`, and front matter takes its own
  turns in the merge (core 119a2be, 0109).
- M4, links: done (Mac 3219685d..c3925562, 0113). The pane reads by
  0097 (`englishChapters`, `counterparts`, `readerVerse` with `holds` from
  `LampLibrary.titleVerses(moduleID:)`, core dcf3aa19). Links resolve
  through `resolveCommentaryLink` to a note, block, front matter, book
  section or passage; the pane goes away to a note's own chapter with Back
  and Open in Reader, and `readerOpens` places the reader. Book anchors
  are found by `LampBlockAnchor.find`, a figure's child landing on the
  child, and `lampbible://commentary` links open from outside.
- Step 7's half, 7.2, landed (Mac f1e2a367..e5fb285d, record 0095). The
  Mac's pictures arrive as manifest members only, and its first copies
  are published from it.
- The translation track on the Mac (0090): commit 2's footnote half
  landed (Mac 297f852d..d55e7dac, 0098); its old-import check trusts only
  stored tag text (`textIsStored`), and its quiz page reads annotations by
  code point (Mac e302f63a..0795d5c3, 0101). Its right-to-left markers
  stay in order without isolates: a figure space between markers at one
  place, with one link per group, so nothing invisible is stored (Mac
  e39ed31a..78eb333d, 0107). The rest landed as 0118 (Mac
  bbc4d836..06b6e9c5): a chapter's apparatus read once by
  `chapterApparatus` (176 per-verse reads at about 30 ms became one at
  about 2 ms); poetry lines through `LampVerseLayout.runs` (amending
  0098's run-boundary clause); cross-reference markers, a label or †,
  grouped under 0107, opening an inline panel whose rows open in the
  passage's own translation, hidden by an Appearance setting that is on by
  default; styled notes through `resolvedContent`; heading kinds; and
  lines carried on in Continuous Paragraph Flow as the phone does. 0118
  keeps three edges open: a letter label in a Hebrew verse under a stacked
  Latin name, VoiceOver for the new markers, and lines in scripture
  previews.

**Converter** (modules-dc, in lamp-bible-modules, a private repository):
- The study Bible is staged as 2.3, and its first picture copies are
  published from the Mac: the owner copies the converter's staged folder
  into the Mac's `Media/Commentaries/<module>/`, since the converter writes
  neither the Mac's library nor the server.
- Its translation kinds and cross-references are written (dd0bfc8).

## Open follow-ups

Everything core's commentary work left open, by area. Each names the
record that holds it.

**Import validation.** An imported commentary archive is checked for its
column names only (`validateImportSchema`), so a reader can meet what no
file core builds holds. The readers and the resolver survive each case;
the follow-up is to refuse such an archive at import. (0074)
- UTF-16 encoding, and `NOCASE` collations on id, module, section and
  parent columns.
- A BLOB id beside TEXT ids: a BLOB and a TEXT id of the same bytes are one
  id once read as text.
- A NUL in an id, which GRDB reads only up to the NUL.
- Fractional numbers are settled: the page and the resolver read every
  stored number exactly, through one `wholeNumber` (7daa065, 5a20973), and
  a numbered page takes whole chapters only, the page of no chapter taking
  the rest.
- An untyped string column, such as `id`, `unit_type`, `parent_id`,
  `title`, `suffix` or `declared_id`, holding a number or a BLOB: a GRDB
  `String` read still stops the app on it.
- A unit whose `level` or `order_index` isn't a whole number is skipped by
  `page` but still opened by `resolve`.
- A NULL book.
- A front-matter table without a key that holds a section twice: the copy
  its link doesn't open can take a place in the search's limit.
- No `parent_id` index, which makes a page scan the table once per batch:
  slow, not wrong.

**Library.** (0074)
- A module is opened by id alone (`databaseURL(moduleID:)`), which prefers
  a local file, so a bundled commentary sharing its id with a local module
  of another kind reads the local one.
- `installedModules()` keys modules by `String`, which merges two ids that
  differ only in Unicode form. Fix both for every read together.

**Sync.** (0075)
- A commentary that appears on a case-sensitive server between the Mac
  gather's listing of `Commentaries/` and the pass's own listing can let the
  pass install `r` and upload `R`'s first copy from their shared Mac folder.
  Follow-up: a check at send time in the pass, which touches the Lean model
  and the coverage boundary.
- Record 0013's case-collision rule refuses two downloads that differ only
  in case, but not a download against a held file of another spelling, and
  the Mac's `unchangedSincePlanned` is true when nothing was planned. Books
  and decks are exposed the same way. Found with the Mac's 7.2.
- The Mac's first-poll baseline gap (Mac b218520e), from before 7.2, which
  every kind that is never listed shares: core and the Mac.
- `LampBookMediaFiles.swift`, where the folder-ownership rules live, has no
  entry in `Verification/coverage.json`. Possibly deliberate: ask the
  owner or the Verification session before adding one.

**Media.** (0074, 0075)
- Removing a module leaves its media folder, for every kind: removal
  should delete it.
- A failed picture is fetched by the next pass, with no retry of its own:
  an automatic retry for books and commentaries alike.
- Book media's orphaned cache on the phone: a manifest-named book is
  gathered from the shared `ModuleMediaCache/<id>`, and remote-only book
  ids are published, so a removed module's leftover files could be
  published as a book's. Gather a remote-only book id only from a folder
  only books use, as commentaries are.

**Search.** (0074)
- Without a usable index, book search and unit search prefilter with the
  accent-sensitive `sqlLikePredicate`, so `*esurr` can miss `résurrection`
  that the index finds. Front matter no longer prefilters; the same fix may
  apply to the others.
- Duplicate front-matter section keys: see import validation.

**Versification.** (0074)
- Five English-only verses, Nehemiah 7:68, Psalm 13:6, Isaiah 64:1,
  Acts 19:41 and 2 Corinthians 13:14, open nothing in a translation
  numbered otherwise. The fix is three or four Lamp-owned versification
  lines, such as `PSA 13:6 = PSA 13:6` and `ISA 64:1 = ISA 63:19`: a data
  change awaiting the owner.

**Readers.**
- The panel and a note's own chapter. Decided by the owner on 2026-11-30:
  the panel may show a note's own chapter, the no-chapter page included,
  where the note's numbering differs from the reader's or the note has no
  chapter, marking that it is away and offering a way back. Briefed to
  both apps; the phone's is done, and the Mac's is M4's first item.
- `wholeNumber` copies: `LampCommentaryBlocks` and
  `CommentarySeriesCompiler` keep their own, the series one rounding a
  float. Consolidate onto the exact `LampVerseCrossReferences.wholeNumber`.
  (0090) Done 2026-11-30: one exact `LampJSONNumber.wholeNumber`.
- The book resolver styles spans and inserts markers by raw scalars, so an
  offset inside a grapheme splits it. Fix `coveredScalars`,
  `markerOffset`, `placedCitations` and `drawnCitations` together, by
  0090's rule: a marker moves to the grapheme's end, a range's start back
  and its end forward. (0090) Done 2026-11-30.
- Personal highlight import skips a verse-0 highlight
  (`LampLibrary`, `components.verse > 0`), so a psalm title's highlight is
  lost. (0090)
- The Mac fingerprints `hasBlocks` on the UI actor and should fingerprint
  `blocksJSON`, and a figure stored with only its content draws nothing
  there until it takes the phone's fallback. (0074)

Left as recorded edges, with no fix planned: a 2.2 footnote span whose
`id` and `data.footnoteId` differ (0074); a book whose id is `Commentaries`
on the Mac (0074); one overlapping pair of same-kind spans sending a long
text through the full resolve (0074); a file renamed by hand to another
case (0075); the Mac's `EXDEV` date restore (0075); and the writing import
leaving a writing's footnotes field unchecked (0073).

## Verified

Checked in the code before this was written:

- Book media refuses IDs held as another kind
  (`LampBookMediaFiles.swift:248-257`, `:280-292`).
- `JSONSupport.plainText` walks `rows` but not `cells` (`JSONSupport.swift:81-85`);
  book rows are `{cells: [...]}` (`book_schema.json`), so cell text is unsearched.
- An unknown `emphasis` style is drawn italic (`LampBookText.swift`, the
  resolver's `emphasis` case); `link` with `data.url` already exists there.
- `rowSpan` is decoded (`LampBookModels.swift:209-247`) and used nowhere else.
- Unit IDs embed the order index (`CommentaryModuleCompiler.swift:291`).
- The phone decodes verse annotations as a closed enum through `try?`, so one
  unknown type loses the verse's array (iOS `ModuleModels.swift:2244-2252`, `:2651-2653`).
- The phone copies only the columns its own table holds (iOS
  `ModuleSyncManager.swift:508-514`), so new columns are dropped, not fatal.
- The import check requires only today's commentary columns
  (`LampPortableModuleInspector.swift:328-358`).
- There is no bundled cross-references table; `cross_references_json` exists
  only on quiz questions.

# 0062. A 2.3 commentary is read whole or refused

Status: Accepted, 2026-11-28. Step 4 of `../RichModulesPlan.md` (0029), in ten
commits; held by `CommentaryRichUnitTests`, `CommentaryOlderPhoneTests`,
`CommentaryFrontMatterTests`, `CommentarySchemaTests`,
`CommentarySchemaDifferentialTests` and `LinkTargetSchemaTests`. Planned by
Fable, reviewed by Codex at every commit, with the converter's counts for the
study Bible, which the owner converts for personal use.

## Context

A commentary volume of 2.3 gives its bodies as the book schema's blocks,
media, front matter as sections, declared ids and links (0029). A 2.2 volume
is read leniently: a field the compiler does not know is dropped, and step 2
chose to warn rather than refuse. 2.3 has no installed base. Built
leniently, a volume works on one device's reader and then, once a field it
relied on is dropped or misread, on neither.

## Decision

A 2.3 volume is **read whole**: every field it gives is one the builder reads,
or it is refused where it is written, and the compile stops. The inspector
holds the volume to `commentary_schema.json` first, and builds only a volume
the schema admits, dry, so `lamp-module inspect` says what a build would
refuse. A 2.2 volume is read as it always was.

Each rule, and what was rejected for it:

- **Notes (Rule A).** A 2.3 volume defines each note once, at the top, and a
  row carries exactly the notes its own texts cite. Rejected: inheriting a
  unit's notes from its passage or chapter, and the placement pass that guessed
  where a lost marker's note belonged. Ten review rounds found one more
  precedence between scopes, and the rule ended the class.
- **Older readers (Rule B).** Every 2.3 text is written in the form the oldest
  phone that reads 2.3 opens. Only additions are made, and a text that would
  blank it is refused. A blocks body keeps a projection in `commentary_json`.
  Rejected: a projection that dropped what an older phone could not draw.
- **Filed by its own verse.** Each unit is filed under its own `sv`'s chapter
  and listed by verse, a heading before a passage before a note. A section or
  passage gives its `sv`, and no unit starts before the one it is in.
  Rejected: a place guessed from a parent. Five review rounds found a child
  above its parent, or a place no reader could look up.
- **Front matter as sections only.** Its 2.2 fields are refused, since they
  could hide the rest, cite a note nothing defines, or name a picture nothing
  draws. Rejected: keeping them in `front_matter_json` beside the sections.
- **Plain media names.** A media `id` and `filename` are one name of ASCII
  letters, digits, `.`, `_` and `-`, at most 255 bytes, in no folder. The
  study Bible's 314 names keep to it. Rejected: the shared path check, which
  review found let one more unsyncable name through in each of six rounds.
- **The schema's shape.** `commentary_schema.json` is one file, switched on
  `schemaVersion`. Its 2.3 branch copies the book's block definitions, closed
  to the fields each reads, and a test holds the copies equal to the book's.
  It has its own `linkTarget`, since an omitted kind there is a commentary.
  Rejected: a cross-file `$ref`, which would bring the book's link rule, could
  not be closed, and is resolved differently by each validator. The schema
  does not state what compares one value with another or reads the volume
  whole; the README lists those checks, and a differential test holds that
  what the schema admits, the builder accepts.
- **The schema is the gate.** The inspector evaluates a 2.3 volume against
  the schema, embedded in the library and held byte-equal to the file, and
  refuses one it fails, at each failing JSON pointer, before the builder
  runs. Faults of shape are told first, and faults between values once the
  shape holds. Rejected: "read whole" written by hand, surface by surface.
  Eight review rounds each found one more field the builder took and the
  schema refused: a root `blocks`, `meta.autor`, a block of type `heding`,
  a span of type `emphais`, a note's prose in a `text` beside its content,
  a style of `true`, a paragraph with no content, a number no JSON holds.
  The differential test held only one direction, so it could not see them.
  The hand-written checks stay behind the gate, where they no longer fire,
  until a follow-up removes them. Measured on a 2 MB, 879-verse volume in a
  Release build: the pass first took 4.4 s, nearly all of it casting
  Foundation objects at every keyword. Compiled once to native nodes, over
  a value converted once, it takes 0.4 s. Its first form also overran a
  test thread's stack in Debug, until each keyword that walks further in got
  its own small frame. What the gate cannot close is the other direction, a
  field the schema admits and the builder drops. For that, the examples give
  each form, and each must reach a column.

## Consequences

The phone landed the stored shape the same day as core (its v46 migration).
Readers that draw blocks, media and front matter are step 6, and the media
sync kind is step 7. The recorded edges each rule left are in the plan.

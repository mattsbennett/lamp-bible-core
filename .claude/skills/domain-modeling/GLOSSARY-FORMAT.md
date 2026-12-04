# GLOSSARY.md format

One glossary, at core's root, grouped by area.

## Structure

```md
# Lamp

{One or two sentences: what Lamp is.}

## Reading

**Translation**:
{One or two sentences: what it is.}
_Avoid_: version, Bible

**Companion**:
A second **Translation** shown with the reading one, beside or stacked under it.
_Avoid_: parallel, secondary

## Writing

**Writing**:
{What it is.}
_Avoid_: devotional (in anything a reader sees)
_In code_: devotional
```

## Rules

- **Be opinionated.** Where several words name one thing, pick the best and list
  the rest under `_Avoid_`.
- **Keep definitions tight.** One or two sentences. Say what it *is*, not what it
  does.
- **Bold other glossary terms inside a definition** (`**Translation**`), and let
  the sentence say how the two relate.
- **Only Lamp's own concepts.** General programming ideas (caches, timeouts,
  actors) don't belong, however much Lamp uses them. Ask: is this a concept
  unique to Lamp, or a general one? Only the former belongs.
- **`_In code_` only where the code's name differs** from the term — a type, a
  key or a module ID a session might otherwise copy into what a reader sees, or
  "fix" to match. Never more implementation than the one name.
- **Group under the area headings** (Reading, Commentary, Library, Writing, Sync,
  Chat, Decks); add a heading when a cluster appears, never a heading for one
  term.
- **The term is what a reader of the app sees.** Where the UI and the code
  disagree, the UI's word is the term.

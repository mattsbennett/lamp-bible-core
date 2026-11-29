# 0068. A book figure is stored with its words as its content

Status: Accepted, 2026-11-28. Step 5 of `../RichModulesPlan.md` (0029):
`LampBookStoredContent`, called by the book compiler and the inspector. Held
by `BookFigureProjectionTests`, with `FrozenBookModel` (the block model from
before figures, 372f856^). Planned by Fable, reviewed by Codex.

## Context

A book's `figure` block holds a printed object's parts: title, subtitle,
caption, children, notes, legend. Today's book readers, on the phone and the
Mac, know no figures, and draw a block of a type they don't know as its
`content`. Search reads a section the same way. The study Bible's library book
has 322 figures, none of which gives a `content`, and 139 have no picture at
all: on today's readers they would be drawn blank, and their words unfound.

## Decision

When a book is built, each figure is stored with `content` set to the
projection of its parts (`LampBookDrawnText.projection(of:figures: .asParts)`),
annotations kept. A figure with no words stores no `content`. Every other
block, and every other key of a figure, is stored as written, so no block
moves and no reading position changes. The inspector judges the same stored
blocks, and warns where an author's own `content` is replaced. It also warns
of what a figure holds that its projection leaves out: a key or value the
model doesn't read (`LampBookUnread.paths`), and a field of the figure or a
child that the walk doesn't draw (`LampBookDrawnText.undrawnFields`, the
check a 2.3 commentary refuses by). Nothing is refused: every book that built
before builds now.

Rejected:

- Keeping an author's `content` beside the parts. That is two truths, and
  brings back a figure found by search but drawn otherwise. The inspector used
  to ask for one; it now says it's replaced.
- Refusing a figure that gives `content`. It would stop books that work today.
- Commentary 2.3's older-reader filter on the projection. The book resolver
  passes over an annotation type it doesn't know, so a filter would only drop
  small capitals and link targets.
- A schema gate for books, as 2.3 commentaries have (0062). The book compiler
  stores a section's content verbatim and writes one key, so it has no
  per-field reading to leak; and a gate would refuse books that work today,
  such as tables whose `caption` no reader draws.
- `LampBookDrawnText.figureText`, which joined a figure's words with spaces:
  a table read as one run-on line, and links were lost. Removed.

## Consequences

- A row's cells in a figure's stored `content` are joined by `│`, as in
  commentary 2.3's projection; in its search text, which snippets are cut
  from, by a space, as a table's are, so a quoted phrase across cells is
  marked.
- A figure whose only parts are a page or footnote marker keeps them as its
  `content`, which readers draw.
- A figure of pictures alone shows nothing on today's readers. Its pictures
  are step 6's.
- A JSON book imported by an app built on an older core keeps blank figures
  until rebuilt.

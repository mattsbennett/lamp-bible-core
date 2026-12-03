# 0139. The gallery inserts a drawn template

Status: Accepted, 2026-12-03. `lamp-bible-macos`: `LampStudioGallery`,
its table of the kit's nine templates, and `LampStudioDesigner.tile` and
`drawTemplate`; held by `StudioGalleryTests`. The slide design layer plan's
item 10 (`../SlideDesignLayerPlan.md`), its seventh commit.

## Context

The kit ships nine templates (0119 to 0124), each a page Studio can draw
from the kit alone (0135). An author choosing one should see it as it
would look in this deck, and get a slide ready to write in, not a design
with nothing in its frames.

## Decision

- **Tiles drawn in the deck's look, in memory.** The gallery shows each
  template drawn with its default settings in the deck's theme and shape,
  small, and writes nothing: a tile is a picture held while Studio is
  open, never a file.
- **Inserting draws the template whole, as one step of undo.** The
  template is drawn at the deck's size, its still written into the library
  and held from the prune until the deck on screen names it (0137), and the
  slide is made at once, in one edit: the design written whole through
  0133's path, so its frames are the page's and the still is drawn from
  its settings.
- **Words in each frame.** Each frame the page drew gets one block, of the
  first kind the frame takes in the order title, subtitle, body,
  quotation, scripture, citation, holding placeholder words for that kind,
  and naming the frame, so the author writes over words already in place.
- **A plain layout from a table.** Each template's row gives its name in
  the gallery and the layout an older Lamp, which draws no composition,
  lays the blocks out in: a title layout for the statement and section
  templates, quotation for the quote, title and body for the rest.
  The table has a row for every template the kit lists, and a test holds
  them to each other.

## Rejected

- **Inserting the design and drawing it after**: the deck would hold a
  design whose still wasn't drawn, against 0133, and the drawing landing
  would be a second step.
- **Tiles from files shipped with the kit**: they would show one theme, not
  the deck's.

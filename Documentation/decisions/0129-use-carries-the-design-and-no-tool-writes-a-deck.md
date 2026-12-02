# 0129. `use` carries the design, and no tool writes a deck

Status: Accepted, 2026-12-02. `lamp-bible-macos` 8dee2c9a: `render_design`'s
`use`, `{design, composition, background?, note}`, written through core's
`LampPresentationSlide.write(design:altText:)`; held by `DesignToolTests`'
`aDesignDrawsInItsSlidesThemeAndWritesOnlyItsStill` and
`aDesignWithNoFramesIsUsedWithABackgroundForAnOlderLamp`. The slide design
layer plan's item 8 (`../SlideDesignLayerPlan.md`), its eighth commit.
Amends 0115.

## Context

0115's `use` was a background block naming the still and a composition, to
paste into a slide, since core then had no `design` key. With the key
(0127), a design pasted as a background block would be read as an ordinary
picture, softened, and drawn by a shipped phone under a layout's words. An
agent needs to paste what core reads as a design, and an older Lamp a block
only where it can draw it.

## Decision

**`use` is `{design, composition, background?, note}`: the slide's design
(the page, the settings applied, the still, and `drawn`, its `with` and
frames), the composition of the frames as before, and a background block
naming the still only where the page drew no frames. Core's one writer
makes it, so there is one rule for the block. The agent pastes it; no
tool writes a deck.**

- **One writer.** `write(design:altText:)` decides the block, as Studio's
  writer will (item 10), so a tool and Studio can't write a design two ways.
- **No new tool.** 0102 and 0115 keep the deck tools read-only: the agent
  has the deck open and pastes `use`, and both validators catch a bad
  paste.
- **The note says which**: where frames were drawn, that there is no block
  and why; where none were, to put the block first and write its
  `altText`. Both say Lamp draws the still as the slide's ground, unsoftened,
  and to render again after any change.
- **The template matrix is judged as designs.** `DesignTemplateTests.check`
  builds each slide's design as `use` gives it, so 0124's 166 drawings are
  judged unsoftened, as a design is drawn: all need no cover. With the
  kit's old two-sided grain one would: steps in Linen, widescreen, its
  accent numbers covered 0.22 and 0.18 (0122, amended).

## Rejected

- **A tool that writes the design into the deck**: 0102's reasons stand,
  and the agent already holds the deck it would write over.
- **`use` keeping a background block always**, for an older Lamp: on a
  framed design it lays a layout's words over cards drawn for frames.

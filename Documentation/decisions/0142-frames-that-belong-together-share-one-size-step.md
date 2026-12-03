# 0142. Frames that belong together share one size step

Status: Accepted, 2026-12-03. Core: `LampPresentationFrame.sizeWith`,
`LampPresentationComposedPlan.sizeGroups`, the canvas's
`groupSizes(from:in:across:theme:unit:)` and `LampGroupFitProbes`,
`LampPresentationFrameFit.sizedBy`, and two validator warnings; held by
`LampSlideSizeGroupRenderTests`, the grouped arrangement of
`LampSlideSurfaceAgreementTests`, `LampPresentationCompositionTests` and
the validator's pin. The slide design layer plan's replacement for item 11
(`../SlideDesignLayerPlan.md`, 0141), planned by Fable. `lamp-bible-macos`'s
half, in its commits after core's: `validate_deck.py` mirrors the key, the
kit writes it, and `render_deck` says whose words set a group's size.

## Context

A composed slide's frame fits its words by stepping down its own sizes,
an eighth at a time, until they fit (0058). Each frame does so alone, so
in a design's table one long cell is set smaller than the rest of its row,
and a row that should read as one size reads as several. The owner asked
for the cells of a table to read alike, and chose this over setting their
words in WebKit (0141).

## Decision

- **A frame names the frames it is sized with**: `sizeWith`, a lenient key
  like the rest of a frame's (0058). Matched exactly, with nothing
  trimmed; an empty one is none; one that isn't text is drawn as none and
  warned of. Written by the design kit (`data-lamp-frame-size-with`): a
  table's heads are one group and its cells another, a cards template's
  bodies one. Not inferred from geometry: that would change decks already
  written, and guess wrong on columns of unequal width.
- **A group is the drawn frames with words, holding no picture or chart,
  that give one name, two or more.** A frame holding a picture or chart
  sizes alone, and is warned of; a frame with no words has nothing to
  size; a name only one frame gives is no group, and the slide draws as it
  would without the key.
- **The group shares a step, not a size.** Each member needs the step of
  the largest of its sizes that fits it, height and widest word, as it
  would alone; the group takes the deepest any needs, each member on its
  own ladder of sizes. Frames of one size are set at one size; frames of
  different sizes keep their ratio until one reaches the smallest. Titles,
  citations and captions follow their frame's prose, as they always have,
  and a frame's own `type.scale` stands.
- **A member that runs past its frame even at its smallest doesn't speak**:
  it is drawn and reported alone, cut, as any frame is, so one bad cell
  doesn't drag its row to the floor. A group none speaks for draws frame by
  frame.
- **A reveal doesn't move the step.** Parts still to come are laid out in
  place and drawn clear, so every block counts, shown or not.
- **Drawn as it is said.** Where a slide has a group, the canvas lays out
  each member's sizes unseen under the frames, always, reads them with
  `overlayPreferenceValue`, and draws the members over them at the group's
  step. The fit report reads the same probes through the same function,
  so `render_deck` and Studio say what is drawn: each member's size, and
  `sizedBy`, the member whose words set the step.
- **The words drawn in that overlay reach the readability judge** in the
  one `ImageRenderer` pass that draws them; that was the plan's gate, and
  the agreement test's grouped arrangement holds it (a mark for every
  frame of the group, and no new disagreement).
- **Phones**: a shipped phone ignores the key and opens the slide, drawing
  each frame alone; a phone that saves the slide drops it, as it drops any
  key added after it shipped. The remote protocol is unchanged.

## Rejected

- **Changing only the fit report.** The size drawn is chosen by the
  frame's `ViewThatFits`; a report that grouped while the drawing didn't
  would lie.
- **A `Layout` choosing the step**, refusing one unless every member fits.
  The plan's fallback, had words drawn inside a preference closure not
  reached the judge in one pass. They did, and a layout would have
  measured every member at every step, and drawn candidates it had to hide.
- **One size for the group**, the smallest any member needs. Frames of
  different sizes would lose the ratio their author gave them.
- **Letting an overflowing member set the step.** One cell no size can hold
  would set its whole row at the smallest size and still be cut.

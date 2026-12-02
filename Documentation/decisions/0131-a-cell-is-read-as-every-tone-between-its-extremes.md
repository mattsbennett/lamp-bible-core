# 0131. A cell is read as every tone between its extremes

Status: Accepted, 2026-12-02. Core: `LampPresentationBackdrop.contrast(of:over:scrim:opacity:)`,
the judge's one contrast over cells; held by `LampPresentationCellRangeTests`
and `LampSlideSurfaceAgreementTests`' `aSoftenedCellSpanningTheInkFails`.
Codex's second round on item 8 of the slide design layer plan
(`../SlideDesignLayerPlan.md`), ruled by Fable. Amends 0071 (each frame is
made readable) and 0128 (a design's still is read unsoftened).

## Context

The judge keeps two colours a cell, its darkest and its lightest, and
asked an ink to read against each (0071). That holds where every tone in
the cell lies on one side of the ink. Codex's second round on item 8 gave
a case where it doesn't: `#767676` words over a `#767676` ground ruled with
thin black and white lines. Read unsoftened (0128), each cell's extremes
are the lines, and the ink reads 4.62:1 on black and 4.54:1 on white, so
it was kept with no cover, though the words lie mostly at 1:1 on the
ground between. The same can happen softened, where wide stripes blur
into a cell from a dark grey to a light one, and over a ranged video's
greys under a wash, each judged as a cell from the least a grey washes
to to the most (0072, amended).

## Decision

**A cell is read as every tone between its darkest and its lightest.
Where that range, with the cover laid, holds the ink's own luminance, the
cell is counted at 1:1. Otherwise its nearer extreme decides, as before.**

- **One function.** The rule is in the judge's single contrast over cells,
  so the softened and unsoftened readings, a layout's bands, a frame's
  cover, a rule's ring, the survey, the wash solve and a ranged video's
  greys all follow.
- **At the covered range.** The range is taken with the cover laid, so a
  cover that moves the whole range to one side of the ink lifts the cell,
  and `leastScrim` still finds the least cover that does.
- **Why the ink's luminance.** Contrast falls toward the ink's luminance
  from either side, so a range that doesn't hold it reaches its worst at an
  extreme, which the old rule read; one that holds it reaches 1:1 inside.
  So a range meets the ink's failing band exactly where an extreme falls in
  it or the range holds the ink.

## What it moved

Nothing measured. The golden deck's re-count (item 5's
`GoldenDeckWashRecountTests`) gives the same figures to the line: one frame
covered as stored, none at the least washes, six with the original loop
put back, none once solved, each residual at 0.63. The agreement test's 431
cases and the template matrix's 166 drawings read as before.

## Rejected

- **Each pixel's tone kept in the cell**, a histogram: the cells are the
  judge's grain (0071, 0128), and a range is what the two extremes already
  bound.
- **A per-cell occupancy mask**, to say how much of a cell a line takes:
  for a rule that over-fails a kit numeral crossed by a line, which it
  didn't.

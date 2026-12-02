# 0131. A cell is read as every tone between its extremes

Status: Accepted, 2026-12-02. Core: `LampPresentationBackdrop.contrast(of:over:scrim:opacity:)`,
the judge's one contrast over cells; held by `LampPresentationCellRangeTests`
and `LampSlideSurfaceAgreementTests`' `aSoftenedCellSpanningTheInkFails`;
the covered corners by `LampBackdropCornerTests` and
`aCoverThatReordersACellsTonesIsJudgedByItsCorners`. Codex's second round
on item 8 of the slide design layer plan (`../SlideDesignLayerPlan.md`),
ruled by Fable. Amends 0071 (each frame is made readable) and 0128 (a
design's still is read unsoftened). Amended 2026-12-02, Codex's third
round, ruled by Fable: a covered cell is read between its corners.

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
- **Covered, between its corners.** A cell keeps, beside its darkest and
  lightest, its corners: the least of each channel within it and the most
  (`Cell.floor`, `Cell.ceiling`). A cover or a wash mixes each channel
  toward its colour alike, and luminance rises with each channel, so every
  tone in the cell, covered, lies between its corners covered:
  L(cover(floor)) ≤ L(cover(p)) ≤ L(cover(ceiling)). Under any cover, and
  under a wash where the cell's samples aren't kept, the range is taken
  between them. With nothing laid over the picture the darkest and
  lightest are exact, and are used. The sampler keeps the corners on both
  paths, from the same pixels as the extremes; a plate laid under a
  cover (`below`) covers them too.
- **A step at no cover.** The corners bound more widely than the extremes,
  so a cover of almost nothing can read a cell a little worse than none.
  No verdict turns on it, the least cover being searched from 0 up, but
  "more cover never reads worse" holds only from the least cover up.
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

## What the corners moved

The template matrix reads as before, number 5.3% and steps 7.0% over its
5% headroom: a design needs no cover, and uncovered a cell's extremes are
exact. The golden deck's re-count is unchanged to the line. In the
agreement test only the busy picture moved, its blocks saturated so a
cell's corners lie well outside its tones: its frame's cover rose from 0.18
to 0.21 washed at 0.5 and from 0.60 to 0.61 unsoftened, and a citation's
accent there, washed, still and drifting, reads 6.58:1 drawn where it is
judged 5.55:1, past the test's 16% the other way; those two are named among
its known disagreements, 23 in all.

## Wrong first

The rule first took the covered range as the darkest and the lightest,
each covered. A cover mixes in sRGB, which can reorder a cell's tones:
Codex's third round gave `#606060`, `#8000FF` and `#60C040`, where the grey
is darkest uncovered, and under a third of pure green the purple falls
below it. Judged by the two extremes covered, black read 5.65:1 there; the
purple gives 3.30:1. Every tone was kept as a sample on the softened path,
but the unsoftened path keeps none, and a cover was never chosen again from
samples as a wash is.

## Rejected

- **Each pixel's tone kept in the cell**, a histogram: the cells are the
  judge's grain (0071, 0128), and a range is what the two extremes already
  bound.
- **The cover's extremes chosen again from samples**, as a wash's are:
  the unsoftened path keeps none, a hundred a cell, and the search lays a
  dozen covers a cell. The corners are six values a cell.
- **A per-cell occupancy mask**, to say how much of a cell a line takes:
  for a rule that over-fails a kit numeral crossed by a line, which it
  didn't.

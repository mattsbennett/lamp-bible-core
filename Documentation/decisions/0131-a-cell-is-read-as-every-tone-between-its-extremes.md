# 0131. A cell is read as every tone between its extremes

Status: Accepted, 2026-12-02. Core: `LampPresentationBackdrop.contrast(of:over:scrim:opacity:)`,
the judge's one contrast over cells; held by `LampPresentationCellRangeTests`
and `LampSlideSurfaceAgreementTests`' `aSoftenedCellSpanningTheInkFails`;
the covered corners by `LampBackdropCornerTests` and
`aCoverThatReordersACellsTonesIsJudgedByItsCorners`. Codex's second round
on item 8 of the slide design layer plan (`../SlideDesignLayerPlan.md`),
ruled by Fable. Amends 0071 (each frame is made readable) and 0128 (a
design's still is read unsoftened). Amended 2026-12-02, Codex's third
round, ruled by Fable: a covered cell is read between its corners; and
again in its fourth: a covered cell whose tones are kept, a softened
reading's, is read over those tones covered, and a layer of nothing lays
nothing.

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
- **Covered, over its tones where they are kept.** A softened reading
  keeps nine samples a cell, and each cell has them as its tones
  (`Cell.tones`, held in the cell), with what lies over them, a wash or a
  plate (`Cell.laid`, two places in the cell; a third layer, which nothing
  lays, leaves the corners). Under a cover the range is taken over those
  tones covered: exact for the reading, as a wash's extremes are chosen
  again from its samples (0111).
- **Read fast where the corners already read.** The search asks only
  whether words reach a target (`reads`), a dozen times a block. A covered
  cell with its tones is read first between its corners, two luminances,
  and over its nine only where the corners fall short: the corners bound
  the tones, so a pass on them is a pass on the nine, and the verdict is
  the judge's own, `contrast(of:over:scrim:opacity:)` at the target, by
  construction (`LampPresentationFastVerdictTests`).
- **Else between its corners.** A cell also keeps its corners: the least
  of each channel within it and the most (`Cell.floor`, `Cell.ceiling`). A
  cover or a wash mixes each channel toward its colour alike, and
  luminance rises with each channel, so every tone in the cell, covered,
  lies between its corners covered: L(cover(floor)) ≤ L(cover(p)) ≤
  L(cover(ceiling)). An unsoftened reading keeps no tones, a hundred a
  cell, so under a cover its range is taken between them, and so is a
  washed cell's whose samples weren't kept. With nothing laid over the
  picture the darkest and lightest are exact, and are used.
- **A layer of nothing lays nothing.** A plate laid under a cover
  (`below`) at an opacity of 0 leaves the cell as it is, its extremes
  exact, as with no layer.
- **A step at no cover, on corners only.** The corners bound more widely
  than the extremes, so on a reading that keeps no tones a cover of almost
  nothing can read a cell a little worse than none. Over tones there is no
  such step. No verdict turns on it, the least cover being searched from 0
  up and solved at the cover drawn (0071), but "more cover never reads
  worse" holds only from the least cover up.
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
judged 5.55:1, past the test's 16% the other way; those two were named
among its known disagreements until the fourth round's tones.

## What the tones moved

The template matrix reads as before, number 5.3% and steps 7.0%: a
design's still keeps its corners, and needs no cover. The golden deck's
re-count is unchanged to the line. In the agreement test the busy
picture's softened frames are covered at 0.18 again, as before the
corners, and judged within 0.02 of it; its unsoftened frames keep the
corners' 0.61. The two disagreements the corners added are gone, 21 known
again. The golden deck's Least solve, optimised on this Mac from a quiet
start, back to back with the third round's build, takes 0.247 s and
0.250 s on its slowest slide and 0.090 s at its median, where the third
round took 0.278 s and 0.289 s, and 0.093 s and 0.091 s.

## Wrong first

The rule first took the covered range as the darkest and the lightest,
each covered. A cover mixes in sRGB, which can reorder a cell's tones:
Codex's third round gave `#606060`, `#8000FF` and `#60C040`, where the grey
is darkest uncovered, and under a third of pure green the purple falls
below it. Judged by the two extremes covered, black read 5.65:1 there; the
purple gives 3.30:1. Every tone was kept as a sample on the softened path,
but the unsoftened path keeps none, and a cover was never chosen again from
samples as a wash is.

The third round then judged both paths between their corners, which was
too blunt on the softened one: Codex's fourth round gave a cell of
`#EE0000` and `#008800`, whose corners are `#000000` and `#EE8800`, the
second lighter than either colour in the cell, so photographs, every deck
of them, would have been covered against tones they don't hold. The
softened path is judged over its nine tones again, exactly, and the
corners kept for the unsoftened one. And a layer laid at nothing was taken
as a cover, the cell read between its corners where nothing was laid:
black over that cell read 1:1 with an empty plate and 4.52:1 with none.
Reading the nine tones then made the Least solve three to four times as
slow, 0.876 s on the slowest slide and 0.386 s at the median. Most of it
wasn't the tones: a cell held them as a slice of the reading's bytes, and
its layers as an array, so every copy of a cell, and the search copies
them a dozen times a block, counted references, and each washed cell
allocated. Held in the cell, and read only where the corners fall short,
it is as fast as the third round.

- **A frame's blocks were each solved at their own cover** (Codex, round 5
  on item 8), while a frame lays one cover for all its words, its most. A
  block that read under its own 15% could fall short under another's 25%,
  and Lamp's own pick, ranked by cover, never asked. Each option now
  raises the frame's shared cover until every block reads under it, at it
  and at the cover drawn for it; an option that can't short of whole ranks
  last. Over random two-block frames in every built-in theme, the words
  read wherever the cover drawn stops short of whole
  (`LampFrameSharedCoverTests`); solved alone, a Vespers frame was drawn at
  0.39 reading 3.17:1.

- **The least cover was found by halving** (Codex, round 6 on item 8),
  which assumes that once a cover reads every greater one does. A
  chromatic shade can carry a picture through the ink's luminance, and the
  cover drawn sits above the need, so the covers that read needn't be one
  run: black over a `#F00000` shade on `#E01070` and `#A0A000` reads at
  40% (and 54% drawn), while halving tried 64% drawn first and ended
  opaque. `leastScrim` counts up in hundredths and takes the first that
  reads (`LampLeastScrimTests`). The golden deck's Least solve, optimised
  here at a load of about 2.5, takes 0.295 s on its slowest slide and
  0.105 s at its median.
- **A washed cell's corners were washed from the cell's own** (Codex,
  round 6 on item 8), which bound only its two extremes where `samples` was
  set on a reading directly; the corners now bound every sample too.

- **A laid-out slide's band was drawn at the most its members needed,
  but each member was solved alone** (Codex, round 7 on item 8), as a
  frame's blocks were in round 5. Two blocks close enough to share a band
  fell short under it in the built-in themes: Olive Grove's at 2.35:1,
  Linen's at 3.46, Harbour's at 3.51. Each option now raises its needs
  band by band until every member reads under the cover its band draws
  (`everyBlockReadsUnderItsLayoutBand`).

- **A stepwise slide's partial bands were never judged** (Codex, round 8
  on item 8): the canvas joins only the blocks shown, and two of three
  shown could draw a band one of them fell short under. Every member of a
  band now carries its whole band's strength, whoever else is shown.
  Hiding blocks only splits a band, so any band a step draws is at a
  strength each member was judged at over its own cells, with no reveal
  order needed. An early step draws the cover its band will end at, and
  the cover never changes as blocks arrive (`aBandsMembersNeedItsWholeStrength`).
- **Where the judge stops** (planner, round 8 on item 8). The judge was
  found short in every round of item 8, each case narrower than the last:
  a fix that added a case opened the next. From here a judge fix is taken
  only if it removes a state or is one sound bound; a case that needs a
  chromatic cover and adversarial pixels besides is recorded as a known
  limit. A seeded property test, judged against brute-force pixel truth,
  takes the reviewer's place in finding them (`LampBackdropPixelTruthTests`).

## Rejected

- **Each pixel's tone kept in the cell**, a histogram: the cells are the
  judge's grain (0071, 0128), and a range is what the two extremes already
  bound.
- **Corners on both paths**, as the third round had it: too blunt where
  the tones are kept (**Wrong first**).
- **The unsoftened path's hundred tones a cell kept**, to judge it
  exactly too: 4 MB a reading, read a dozen times a cell by the search.
  The corners are six values a cell.
- **A per-cell occupancy mask**, to say how much of a cell a line takes:
  for a rule that over-fails a kit numeral crossed by a line, which it
  didn't.

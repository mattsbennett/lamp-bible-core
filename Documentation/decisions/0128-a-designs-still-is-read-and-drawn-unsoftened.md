# 0128. A design's still is read and drawn unsoftened

Status: Accepted, 2026-12-01. Core: `BackdropLook.under`, the sampler's
unsoftened read (`LampPresentationBackdropSampler.unsoftened(_:shown:columns:)`),
the canvas's `softensPictureBehind`; held by
`LampSlideSurfaceAgreementTests`' unsoftened and design rows and their
cell-grain ceiling, `anUnsoftenedReadingTakesEachCellsExtremesOverItsHundred`,
`anUnsoftenedPictureIsNeverWashed`, `aDesignsStillIsReadAtItsOwnPixels`,
`thePixelUnderAFramesWordsIsTheStillsOnAHairline` and
`LampPresentationAssetImageCacheTests`'
`softenedAndUnsoftenedReadingsOfOneFileAreKeptApart`. The slide design
layer plan's item 8 (`../SlideDesignLayerPlan.md`), its first and fourth
core commits. Amends 0071 (the picture is softened under every word) and
0124 (judged on the softened path). Amended 2026-12-02 by 0131: each cell
is read as every tone between its extremes.

## Context

0071 softens the picture behind under every shown word, four design units,
and has the sampler soften before it reads, so what it measures is what
the words are drawn over: detail as fine as a letter's strokes competes
with the letters. A design's still is drawn for its words, its cards,
hairlines and grain placed by the page; softened, the cards' edges would
smear under the frames, and 0124's templates were judged on that softened
path only.

Softening was three things: the sampler's blur, and the canvas's two
blurred copies (a layout's bands, a frame's covers). The sampler read nine
averages a cell, which matched what is drawn only because the blur had
spread every detail across them.

## Decision

**A design's still is drawn as the page drew it, with nothing softened
under the words, and read so: at its own pixels, never scaled, each cell's
darkest and lightest over every pixel of the still that the cell
touches.**

- **Softening is the look's** (`BackdropLook.under`): `.softened(wash:)`,
  as before, or `.unsoftened`. The canvas draws no blurred copy where it
  is unsoftened, at either call site; the reading is cached apart.
- **An unsoftened look carries no wash**, by its type. Its reading keeps
  no samples (a hundred a cell would make 4 MB), and washing a cell's own
  two extremes is 0111's known-wrong path, which can reorder what its
  samples would not. A design reads no wash anyway.
- **The file is read at its own size**, the 1,920 or 1,440 by 1,080 pixels
  `render_design` writes, and each of the slide's 160 or 120 by 90 cells
  takes the pixels it touches: twelve by twelve at those sizes, ten by ten
  at the design's own. A hairline a pixel wide is drawn sharp wherever the
  screen has the pixels for it, so it is read so.
- **The judge doesn't change**, and is stricter: grain and hairlines now
  count, as a cell's extreme wherever they fall in it.
- **A softened reading keeps each cell's tones.** Its nine samples a cell
  are each cell's tones too, held in the cell, so a
  cover is judged over them covered, exactly (0131). An unsoftened reading
  keeps none, and is judged between each cell's corners under a cover.
- **Every picture is read and drawn on the slide's ground.** The sampler
  lays the picture on the slide's ground before reading it, softened or
  not, and the canvas's two blurred copies lay it on the same ground and
  flatten the two before blurring them, so a picture with clear parts is
  softened as it was read, not into a darker copy of itself.

## The agreement, measured

The sampler's cells equal the drawn cells to 0 of 255 with nothing over
the picture, on an engraving, busy blocks, black and white halves, and a
dark ground with the kit's hairline and grain.

Under the words, the first test held each mark's pixels to its judged
contrast either way, the "reads better" side within 16%. Unsoftened, the
hairline rows read better than judged by 8% to 52%, and busy by up to
15.6%: a hairline is a hundredth of a cell, so every cell it crosses has it
as an extreme, though it is too few pixels to move a share of them. That is
the judge's grain, not a disagreement of what is drawn with what is read.
So on unsoftened rows the test keeps its floor at pixel grain (no mark
short by more than 6%), and holds its ceiling at the judge's own grain:
under each mark, each whole cell's drawn darkest and lightest are the
judged cell's laid under its cover, within 2 levels, the cover taken off
to tell which pixels are darkest and lightest, since a cover mixes in sRGB
and can reorder a cell's colours. A cell under a cover that lets through
less than 3/8 is not checked (taking it off would loosen the check by more
than 8 levels); the 72 marks left with no cell checked, every mark over the
engraving and the halves, are named, so a new one fails.

## What it cost the templates

0124's matrix judged every template needing no cover on the softened
path. Read unsoftened (cards, table, steps and timeline in Vespers and
Linen, number in Linen, widescreen, grain at its default and at 0), one
case needed cover: steps in Linen at grain 1, its numbers `n0` and `n1` in
the accent, a cover of 0.21 and 0.18 (needs of about 0.07 and 0.04), where
softened they had read 4.54 and 4.57 against 4.5. At grain 0 every case
read as softened. The grain, not the hairline: its ±3.5 levels became
cells' extremes. The kit's grain was made one-sided, away from the ink
(0122, amended), rather than the judge loosened, and then every one of
those cases needed no cover, steps in Linen reading 4.58 and 4.62 at grain
1 (4.58 and 4.61 at 0). The whole matrix, 166 drawings, judged on this
path as designs (0129), needs no cover anywhere.

## Wrong first

Commit 1 read the still at the design's units, 1,600 by 900, one sample a
unit. A 1,920-pixel still, `render_design`'s size, was scaled down first,
and a hairline a pixel wide was averaged into a grey the judge read the
words over; drawn at 1,920, the hairline was sharp and the words read
short (Codex, round 1 on item 8). A still of black hairlines every four
pixels on white, under black words at 1,920 and at 1,440 by 1,080, now
holds the floor; read scaled, it fails there.

Codex's second round found two more. A transparent still was read over
black, where the canvas draws it over the slide's ground: on a white slide
the light ink could be chosen for words on white. Every picture is now
read over the slide's own ground, which is in the reading's key. And a
still of 12,000 by 8,000 was decoded whole to be read; an unsoftened read
now takes a picture at its own size up to 3,840 pixels on its longest
side, twice `render_design`'s widescreen width, and scaled down above it.
Its finding that a cell's extremes miss the tones between them is 0131.

Its third round found the canvas didn't match: the sampler read a
softened picture over the slide's ground, but the canvas blurred the
picture alone, laid over the picture as drawn. A half-transparent black
poster on a white slide was read mid-grey and given dark words with a
light cover of 0.15, judged 5.66:1; drawn, the blurred copy darkened the
grey under the words to `#252626`, 1.17:1. The ground laid under the
picture inside the blurred copy wasn't enough until the two were
flattened (`compositingGroup`) before the blur; now the words are drawn
over the grey they were judged on, in both copies.

- **The readings kept were bounded only by count** (Codex, round 5 on
  item 8). Once each cell held its corners, nine tones and two layers in
  place, 64 widescreen readings could hold well over a hundred megabytes.
  Both backdrop caches now also have a byte limit (96 MiB, and a quarter
  of it for washed readings), each reading costing its cells and samples
  (`LampBackdropCacheCostTests`).
- **A cell made from its two extremes kept corners of those two only**
  once its tones were added, so the search's corner shortcut could pass
  an ink an interior tone fails (Codex, round 5 on item 8). `keeping(_:)`
  widens the corners to bound the tones.

- **A still drawn at another size shows blends of its pixels** (Codex,
  round 8 on item 8), and a blend can read worse than either pixel:
  alternating `#FF0000` and `#009500` each read 5.25:1 against black,
  their half blend 2.92:1. An unsoftened cell is now read as its
  per-channel corners, covered or not, which bound every blend of its
  pixels; that also removes the step at zero cover that round 4 met. The
  agreement suite's ceiling is restated: what is drawn lies within the
  judged corners, and on the grey pictures (engraved, half) equals them,
  which still catches a wrong region. The hairline picture was thought one
  hue too, but its blue peaks in the ground and its red in the line, so its
  corners lie outside its pixels and only bound them
  (`anUnsoftenedCellBoundsTheBlendsAResizedStillShows`).

- **A resize blends across a cell's edge** (Codex, round 9 on item 8):
  red and green stripes as wide as a cell each read over 5.2:1 against
  black, but drawn at another width they blend at their edges to about
  2.9:1. An unsoftened cell's corners now reach two pixels past its edges,
  the resize filter's reach (`anUnsoftenedCellReachesPastItsEdges`).

- **The apron's limits** (Codex, on round 9's fix), recorded, not
  changed: two pixels is the filter's reach at the sizes a slide is shown,
  a still drawn at about its own size or half it. Below about a fifth, as
  a 256-wide thumbnail draws it, a resize reaches further, and a pixel past
  the apron can blend in; no one reads a slide's words at that size. At its
  own size the apron is cautious: a line two pixels past a cell that never
  reaches the cell's words still counts against them. Matching the bounds
  to the drawing's own scale is left open; the judge's property test
  holds the limit as a known issue (`LampBackdropPixelTruthTests`).

## Rejected

- **A percentile within each cell** in place of its extremes: it would
  read past a hairline the words lie on, and could let them read short.
- **The 16% ceiling kept, or widened**, for unsoftened pictures: it
  measured the judge's grain, not what is drawn.
- **Softening a design's still too**: it would smear the page's cards and
  hairlines under its own frames.

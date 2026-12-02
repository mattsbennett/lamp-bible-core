# 0128. A design's still is read and drawn unsoftened

Status: Accepted, 2026-12-01. Core: `BackdropLook.under`, the sampler's
unsoftened read (`LampPresentationBackdropSampler.unsoftenedSamplesPerCell`),
the canvas's `softensPictureBehind`; held by
`LampSlideSurfaceAgreementTests`' unsoftened and design rows and their
cell-grain ceiling, `anUnsoftenedReadingTakesEachCellsExtremesOverItsHundred`,
`anUnsoftenedPictureIsNeverWashed`,
`thePixelUnderAFramesWordsIsTheStillsOnAHairline` and
`LampPresentationAssetImageCacheTests`'
`softenedAndUnsoftenedReadingsOfOneFileAreKeptApart`. The slide design
layer plan's item 8 (`../SlideDesignLayerPlan.md`), its first and fourth
core commits. Amends 0071 (the picture is softened under every word) and
0124 (judged on the softened path).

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
under the words, and read so: one sample a design unit, each cell's
darkest and lightest over its hundred.**

- **Softening is the look's** (`BackdropLook.under`): `.softened(wash:)`,
  as before, or `.unsoftened`. The canvas draws no blurred copy where it
  is unsoftened, at either call site; the reading is cached apart.
- **An unsoftened look carries no wash**, by its type. Its reading keeps
  no samples (a hundred a cell would make 4 MB), and washing a cell's own
  two extremes is 0111's known-wrong path, which can reorder what its
  samples would not. A design reads no wash anyway.
- **The file is read large enough** that the part the slide shows has a
  pixel a design unit; the softened read's 1440-pixel copy thins a
  hairline into a grey.
- **The judge doesn't change**, and is stricter: grain and hairlines now
  count, as a cell's extreme wherever they fall in it.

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
1 (4.58 and 4.61 at 0). The whole matrix on this path is still to be run.

## Rejected

- **A percentile within each cell** in place of its extremes: it would
  read past a hairline the words lie on, and could let them read short.
- **The 16% ceiling kept, or widened**, for unsoftened pictures: it
  measured the judge's grain, not what is drawn.
- **Softening a design's still too**: it would smear the page's cards and
  hairlines under its own frames.

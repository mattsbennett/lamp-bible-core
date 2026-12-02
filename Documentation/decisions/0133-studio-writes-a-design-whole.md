# 0133. Studio writes a design whole, its geometry the page's

Status: Accepted, 2026-12-02. `lamp-bible-macos` 789bfa84:
`LampStudioDesign.applying(_:to:asking:settings:altText:)` and
`mergedFrames(page:drawnBefore:current:)`; held by `StudioDesignTests`. The
slide design layer plan's item 10 (`../SlideDesignLayerPlan.md`), its
first commit; where the still goes, its fourth (`LampStudioStill`, held by
`StudioStillTests`).

## Context

Studio will let an author change a design's settings and redraw it (item
10). A drawing takes time, the author may change something meanwhile, and
undo restores whole decks. A deck that held settings its still wasn't drawn
from, or a still with frames its slide no longer has, would draw words over
the wrong cards.

## Decision

- **Whole, once the drawing lands.** A control changes what Studio asks
  for; the deck changes only when a drawing comes back, and only while its
  slide still asks for what was drawn: the same page and settings, and the
  theme, ground and shape it was drawn in (`LampDesignTool.theme(of:in:)`).
  Otherwise the drawing is dropped. So the deck only ever holds a design
  whose still was drawn from its settings.
- **The still into the library**, before the design is written: the
  library's `Presentations/Assets`, where a deck's pictures are, as
  `<template>-<8 hex>.jpg`, by `render_design`'s encoder and naming
  (`LampDesignTool.writeStill`), so the same drawing is the same file under
  the same name whichever wrote it. A still is never written over another
  picture: one already there under its name with the same bytes is reused,
  and one with other bytes left alone, the still then named by sixteen hex
  digits, then by all of them, since a deck's picture is the same file at
  its path for good (0007; Codex, on the fourth commit). It is placed by
  the renderer's publisher, which stages it, checks for cancellation and
  renames it in. A still the deck
  no longer names is pruned with the deck's other unused pictures.
- **Through core's writer**, `write(design:altText:)` (0127): a frameless
  drawing gains a background block naming the still for an older Lamp; a
  framed one loses it.
- **Geometry is the page's; the rest merges three ways.** Each frame the
  page drew takes the page's place and size. Its other fields (`align`,
  `anchor`, `size`, `ink`, `backing`, `rule`, `type`) are the page's,
  unless the author changed one since the last drawing (the slide's frame
  against `drawn.frames`), which then stays the author's. A frame the page
  drew before and no longer draws goes; one the author added, which the
  page never drew, stays, after the page's.

## Limits

- **A race at a shared name.** Between finding a still's name free and
  renaming it in, another writer could put a different picture there under
  the same eight hex digits, and it would be set aside. Two writers would
  have to draw different pictures whose hashes share 32 bits, from the same
  template, in the same instant. A rename that refuses a taken name doesn't
  exist on every volume Lamp writes to, and a publisher of Studio's own
  brought new faults of its own (Codex, rounds 2 and 3 on the fourth
  commit), so this is left.
- **An import at a shared name.** A deck imported from a workspace whose
  still has the same eight hex digits as a different Studio still in the
  library replaces the library's copy, as an import does any picture of
  the same name. The same 32-bit coincidence, between two Macs' drawings.

## Rejected

- **Writing the settings as the control moves**, and the still later. The
  deck would hold settings its still doesn't show until the drawing landed,
  and undo between the two would restore a mismatched pair.
- **The author's geometry winning.** Frames must lie on the surfaces the
  page drew (G2); a frame moved off its card would set words beside it.

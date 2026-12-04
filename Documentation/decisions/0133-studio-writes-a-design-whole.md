# 0133. Studio writes a design whole, its geometry the page's

Status: Accepted, 2026-12-02. `lamp-bible-macos` 789bfa84:
`LampStudioDesign.applying(_:to:asking:settings:altText:)` and
`mergedFrames(page:drawnBefore:current:)`; held by `StudioDesignTests`. The
slide design layer plan's item 10 (`../SlideDesignLayerPlan.md`), its
first commit; where the still goes, its fourth (`LampStudioStill`, held by
`StudioStillTests`). Amended 2026-12-04: a design whose page is in its
deck's writing's workspace on this Mac is written so too, its controls
read from that page (0154).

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
  look it was drawn in, its theme's tokens, ground and shape as the page is
  handed them (`LampStudioLook`, 0138),
  and while the slide still holds the design it was asked over, or the one
  the slide's last drawing wrote: a deck reloaded or brought in with
  another design on that slide is left alone. An undo or a redo forgets
  what was asked before the deck changes, so a drawing in flight lands in
  neither deck. Otherwise the drawing is dropped. So the deck only ever
  holds a design whose still was drawn from its settings.
- **The still into the library**, before the design is written: the
  library's `Presentations/Assets`, where a deck's pictures are, as
  `<template>-<16 hex>.jpg`, by `render_design`'s encoder and naming
  (`LampDesignTool.writeStill`), so the same drawing is the same file under
  the same name whichever wrote it, and a name stands for its bytes (0136).
  A still the deck no longer names is pruned with the deck's other unused
  pictures, but not while the app holds it (0137): from before it is
  written until the deck on screen names it, and while that deck, saved
  or not, or Studio's undo or redo names it. A drawing superseded while
  it drew writes no still. Where a design's still is gone from the
  library, as another Mac's prune may take it, the Design section says so
  and offers Draw Again, which draws the design as the deck holds it.
- **Controls from the page** (the fifth commit, `LampStudioDesigner` and
  Studio's Design section): a control for each setting the page's schema
  offers but a picture (a toggle, a count, an amount, a choice), shown as
  asked while a drawing is in flight over the design the slide still
  holds, with a sign beside each control whose drawing is on the way, and
  as the deck holds them otherwise, each as the kit's `template` reads it,
  so as the page drew it: a stored `"3"` is the count 3
  (`LampDesignRenderer.Setting.applied`).
  The schema is learnt from a drawing that writes nothing, so opening a
  slide never redraws its design (0130). An edit is one step of undo, a
  drag's drawings one between them.
- **The first drawing**, measured in the app (Release, the owner's Mac,
  quiet) from an edit's asking to the deck holding it, Studio opened on a
  deck with a kit design three seconds after launch: about 400 ms asked as
  Studio opens (397 to 437 ms), about 190 ms half a second on (183 to 198
  ms), and about 220 ms two seconds on, as any later edit is. What the
  first moments cost is the window opening on the main actor, not WebKit
  setting up; the 2 s first drawing measured with the controls did not
  come back.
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

- **A still that goes or comes back on disk alone isn't seen at once.**
  Where sync removes a design's still, as another Mac's prune may (0137),
  or puts it back, and the deck file is unchanged, the Design section's
  Draw Again and the canvas learn of it when they are next drawn, not as
  it happens.

- **An edit in flight when Studio closes, or moves to another deck, is not
  taken.** The control shows the asked value while its drawing is on the
  way, but the deck changes only once the drawing lands, and a window gone
  takes nothing; waiting on a page to close the window would be the worse
  failure, and writing the deck after it would be a second writer.

Left from Codex's review of the fifth commit, as rare or slight:

- **Two edits before the first lands are one step of undo.** A second
  control changed while the first's drawing is in flight asks for both, and
  the drawing that lands holds both, so one undo takes back both.
- **A drawing superseded as its still is written writes it.** Asked again
  in the moment between its drawing and its still being placed, it is
  written into the library before Studio drops it; the unused still waits
  for the prune, and sync may carry it meanwhile.
- **`LAMP_STUDIO_TIMING` can be a drawing behind**: a measuring aid, its
  line written before the drawing's own time is kept.
- **An amount's slider ignores the page's step**, so a value between steps
  can be drawn and kept.
- **A page whose controls couldn't be learnt from one slide** isn't asked
  again from another slide of the same page until Studio is reopened.

## Rejected

- **Readying the designer's session as a deck with a design opens**: its
  offline rules compiled and an empty web view loaded, ruled to shorten
  the first drawing after launch. Measured in the app, it gained nothing,
  the first edit about 400 ms asked as Studio opens with it and without
  (427 to 437 ms with, 397 to 405 without), and about 190 ms half a second
  on either way, and cost about 30 ms where an edit came at once. It was
  removed.

- **Writing the settings as the control moves**, and the still later. The
  deck would hold settings its still doesn't show until the drawing landed,
  and undo between the two would restore a mismatched pair.
- **The author's geometry winning.** Frames must lie on the surfaces the
  page drew (G2); a frame moved off its card would set words beside it.

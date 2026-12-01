# 0120. A design's frame says its scale, ink and rule

Status: Accepted, 2026-12-01. `lamp-bible-macos` 55bab727: `LampDesignRenderer`'s
reader (version 5) and `frames(from:highlights:)`, and `LampDesignTool`'s
report and `use.composition`, held by `DesignKitTests`'
`framesKeepTheirScaleInkAndRule` and `aHexInkIsRefused`, and
`DesignToolTests`. Item 7 of the slide design layer plan
(`../SlideDesignLayerPlan.md`), its second commit. Amends 0115.

## Context

0115 reads four things a page says of a frame: `-align`, `-anchor`, `-size`
and `-takes`. The golden deck's type needs three more. A section title is
56 design units at a title scale of 2.5, not a size of 140, since a frame's
title is set at its scale times its prose and core caps that scale at 3.5
(0104). A hero number is drawn in the accent. A statement stands beside a
rule. Core's frame already has all three, as `type.scale`, `ink` and `rule`
(0066, 0071), so a design can carry them without changing the deck format.

## Decision

**A design's page may give a frame `data-lamp-frame-scale`,
`data-lamp-frame-ink` and `data-lamp-frame-rule`, and `render_design`
carries each into `use.composition` as the frame's `type.scale`, `ink` and
`rule`.** The report's frames carry them too.

- **Scale**: a number from 1 to 3.5, core's
  `LampPresentationResolvedType.scales`.
- **Ink**: `foreground`, `accent` or the name of one of the drawing theme's
  highlights, as written. Never a hex, nor `background`: a design is drawn
  again in whatever theme its deck takes, and its words must follow that
  theme, as the kit's colours do. A hex is refused with a note saying so,
  even one equal to the theme's own colour.
- **Rule**: an edge, `leading`, `top` or `bottom`, and if given a weight in
  design units from 1 to 16, core's `LampPresentationFrameRule.weights`:
  `leading 8`, or `top`.
- **Anything else** is dropped from its frame with a note naming the frame,
  and the frame is kept, as 0115 does for an alignment, anchor or size Lamp
  can't read.
- **The reader's version is 5**, so every fingerprint taken under version 4
  changes: the same page now gives a different composition.

## Rejected

- **A size of 140 for a section title.** It would be inside core's 14 to
  160, but it sets the frame's prose at 140 too, and the readability judge
  and the fit both measure the prose.
- **Ink as any colour core reads**, hex included. A hex fixes the words to
  one theme, the "decided twice" a token kit exists to end: the page's
  colours would follow a change of theme while its words did not.
- **A highlight named but not in the theme drawn**, kept for another theme.
  Core reads such an ink as none and chooses its own, so keeping it would
  hand the agent a composition that silently doesn't do what it says. The
  note tells it now.

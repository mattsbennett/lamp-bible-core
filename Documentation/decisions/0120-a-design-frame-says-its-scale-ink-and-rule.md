# 0120. A design's frame says its scale, ink and rule

Status: Accepted, 2026-12-01. `lamp-bible-macos` 55bab727: `LampDesignRenderer`'s
reader (version 5), `frames(from:highlights:)` and `inkHighlights(of:)`, and
`LampDesignTool`'s report and `use.composition`, held by `DesignKitTests`'
`framesKeepTheirScaleInkAndRule`, `aHexInkIsRefused` and
`anInkNamesAHighlightAsCoreReadsIt`, and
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
  highlights, as written, where core's `frameColor` resolves that name to
  the highlight's own colour and Lamp can read it. So `background` is
  refused with a note even where a highlight takes that name, since core
  reads it as the slide's ground; and a highlight called `foreground` or
  `accent` is read as that colour. Which highlights a frame may name is
  core's rule, not the CSS tokens': a name with an underscore, such as
  `first_covenant`, is kept, and its token reaches the page as
  `--lamp-highlight-first_covenant`. Never a hex: a design is drawn again in
  whatever theme its deck takes, and its words must follow that theme, as
  the kit's colours do. A hex, `#` and six hex digits as core's
  `frameColor` reads one, is refused with a note saying so, even one equal
  to the theme's own colour; `#mercy` is a name, kept where it names a
  highlight.
- **The fingerprint follows the ink.** The highlights a frame may name as
  its ink, and their colours, enter the drawing's fingerprint beside the
  tokens: a highlight whose name is no CSS token's, such as `call out`,
  changes the frames the page reports, so it changes `with` too.
- **Rule**: an edge, `leading`, `top` or `bottom`, and if given a weight in
  design units from 1 to 16, core's `LampPresentationFrameRule.weights`:
  `leading 8`, or `top`.
- **Anything else** is dropped from its frame with a note naming the frame,
  and the frame is kept, as 0115 does for an alignment, anchor or size Lamp
  can't read.
- **The reader's version is 5**, so every fingerprint taken under version 4
  changes: the same page now gives a different composition.

## Wrong first

Codex's first round on the item found the ink's highlights taken from the
CSS tokens' names, which allow no underscore, so `first_covenant` was
dropped though core draws it; and a highlight named `background` was kept,
which core resolves to the ground. Both now follow `frameColor`, held by
`anInkNamesAHighlightAsCoreReadsIt`.

Its second round found two more. A highlight named `call out`, whose name
no CSS token takes, changed a frame's ink but not the fingerprint, so two
compositions could share one `with`; the ink's highlights and colours are
now fingerprinted (`aHighlightAFrameNamesIsInTheFingerprint`). And a
highlight named `#mercy` was refused as a hex by its first character; a hex
is now `#` and six hex digits, as core reads one.

The fingerprint was found missing an input in item 6's rounds too (0114's
"Wrong first"), and again here: anything the reader resolves from must be
hashed with it. The fix was judged mechanical, one more input of a shape
the fingerprint already has, so it wasn't sent back to the planner.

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

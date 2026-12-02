# 0127. A slide's design, and its still as the picture behind

Status: Accepted, 2026-12-01. Core: `LampPresentationSlide.design` and
`LampPresentationSlideDesign` (its second commit), `plan`'s
`designStill(taking:)`, `LampPresentationSlide.write(design:altText:)`,
`withoutFramedDesignsStill` in `LampPresentationRemoteState.sent`, and the
canvas's choice to draw a design's still unsoftened (0128), and the
validator's `designIssues` and missing still; held by
`LampPresentationSlideDesignTests`, `LampPresentationDesignStillTests`,
`LampPresentationDeckValidatorStackTests`, the shipped-shape tests of
`LampPresentationSlideThemeTests` and `LampPresentationCompositionTests`,
and `LampSlideSurfaceAgreementTests`' design rows,
`thePixelUnderAFramesWordsIsTheStillsOnAHairline` and
`aFallbackBlocksWashIsntRead`, and `LampPresentationDeckValidatorPinTests`.
The slide design layer plan's item 8 (`../SlideDesignLayerPlan.md`), its
second, fourth and fifth core commits.

## Context

Item 6's `render_design` draws a page and writes its still; item 7's kit
and templates draw grounds with cards, cells and columns for frames of
words. Until now the agent pasted the still in as an ordinary background
block, which Lamp drew as any picture: softened, tinted, washed, focused or
moving as the block asked, and drawn by a shipped phone under a layout's
words that knew nothing of the cards.

## Decision

**A slide may carry `design: {page, settings, still, drawn: {with,
frames}}`. Where `still` is a safe asset path, the slide's picture behind
is that still: a block Lamp makes, carrying the path alone.**

- **Read leniently, as a frame is.** A design that isn't an object reads
  as none, remembered as unreadable. A field of the wrong type, or a page
  or still that isn't a safe asset path, reads as absent and is remembered
  by its path (`page`, `settings`, `settings.<name>`, `still`, `drawn`,
  `drawn.with`, `drawn.frames`). A setting is true or false, a finite
  number, or text up to 200 characters. `drawn.frames` are the frames as
  the page gave them, read as a composition's are, kept so a later drawing
  can tell the page's geometry from the author's edits. `with` is opaque
  to core. Unknown keys are ignored and lost when Lamp writes the deck.
- **The still is the picture behind** (`plan.background`), so every reader
  of it follows: the judge, the survey, playback, the credit, thumbnails,
  the presenter, PDF and the remote. It takes the id of the first
  background block naming the same file, so that block's credit and place
  are the still's; a background block naming another file has nowhere to
  go and is reported, as a second picture behind always was. No tint,
  wash, focus, motion or video is read: a page draws its own.
- **A still whose file is missing** draws the slide's ground, its words
  unjudged, as any missing picture behind does.
- **Old phones.** Whoever writes a design writes it through
  `write(design:altText:)`: the design set, background blocks naming the
  old or new still taken away, and a background block naming the new still
  put first only where the page drew no frames. A shipped phone ignores the
  key and draws that block, a ground with nothing laid out for frames. Where
  the page drew frames there is no block, and the remote's projection for a
  shipped remote carries no picture of the design
  (`withoutFramedDesignsStill`), since it would lay its layout's words over
  cards drawn for frames. A remote that draws composition reads the design.
- **Warned of, never refused.** Core's validator warns of a design that
  isn't an object, each field it can't read by its path, a design naming
  no still, a still whose file isn't there, and, where the page drew
  frames, a background block naming the still and a slide with no
  composition to set its words in. The deck skill's `validate_deck.py`
  doesn't say these yet; it is item 8's seventh commit.
- **`plan` reads the design out of line** (`@inline(never)`), being on the
  validator's path under 0100's budget. The stack test's slide now carries
  a design: 348,600 bytes, as without one, against 405 KB.

## Rejected

- **The still as an ordinary background block**, as item 6 pasted it: a
  shipped phone lays a layout's words across cards drawn for frames, and
  everything a block may ask (tint, wash, focus, drift) would move or
  change the still off its frames.
- **The background block naming the still read as it is**: its wash or tint,
  set for an old phone or by mistake, would be drawn over a page that
  draws its own.
- **A design that isn't readable refusing the deck**: a newer writer's
  field would stop an older Lamp opening the deck.

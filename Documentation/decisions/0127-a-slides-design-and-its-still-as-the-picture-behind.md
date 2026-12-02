# 0127. A slide's design, and its still as the picture behind

Status: Accepted, 2026-12-01. Core: `LampPresentationSlide.design` and
`LampPresentationSlideDesign` (its second commit), `plan`'s
`designStill(taking:)`, `LampPresentationSlide.write(design:altText:)`,
`designStillForOlderLamps` in `LampPresentationRemoteState.sent`, and the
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
  the presenter, PDF and the remote. It takes the id and the description
  (`altText`, which VoiceOver says) of the first background block naming
  the same file, so that block's credit, place and words are the still's;
  with none, an id no block of the slide has (`designStillID`). A
  background block naming another file has nowhere to go and is reported,
  as a second picture behind always was. No tint, wash, focus, motion,
  video or clip is read: a page draws its own, and the validator's
  one-video and one-clip checks count none of the block's.
- **A still whose file is missing** draws the slide's ground, its words
  unjudged, as any missing picture behind does.
- **Old phones.** Whoever writes a design writes it through
  `write(design:altText:)`: the design set, background blocks naming the
  old or new still taken away, and a background block naming the new still
  put first only where the page drew no frames. A shipped phone ignores the
  key and draws that block, a ground with nothing laid out for frames. Where
  the page drew frames there is no block, and the remote's projection for a
  shipped remote carries no picture of the design
  (`designStillForOlderLamps`), since it would lay its layout's words over
  cards drawn for frames. Every other picture behind is left out of that
  projection too: the still displaced it, so it is drawn nowhere, and a
  shipped remote would take it as its picture behind and play its clip.
  The step a shipped remote is sent is worked out from the projection as
  it reads it, with no design. Wherever that projection differs from the
  slide, on a slide with a composition or without one, the slide itself
  goes beside it at the room's step, for a remote that draws designs. The next slide, for a remote's Up Next, is sent
  the same way (`sentNext`), the two sharing one projection. A remote that
  draws composition reads the design.
- **Warned of, never refused.** Core's validator warns of a design that
  isn't an object, each field it can't read by its path (a page or still
  set in code is checked as a path too), a design naming
  no still, a still whose file isn't there, and, where the page drew
  frames, a background block naming the still and a slide with no
  composition to set its words in. The deck skill's `validate_deck.py`
  doesn't say these yet; it is item 8's seventh commit.
- **`plan` reads the design out of line** (`@inline(never)`), being on the
  validator's path under 0100's budget. The stack test's slide now carries
  a design: 348,600 bytes, as without one, against 405 KB.

## Wrong first

Codex's first round on the item found four ways the still's block wasn't
quite the slide's: it dropped the fallback block's description, so
VoiceOver said "Image"; its own id, `<slide>#design`, could be a stored
block's, which then escaped the warning of a second picture behind; a
clip on the fallback block was counted as the one the slide plays, so a
held picture's clip was warned of as shown still; and the Mac sent Up Next
the layout projection without leaving a framed design's still out, so a
shipped remote showed it and then dropped it as the slide arrived. And a
page or still set in code, never decoded, wasn't checked as a path.

Its second round found two more. A design that drew no frames went to an
older remote with its fallback block as stored, so a clip or loop on it
could play there though the room never sees it; it now goes as the still
alone, the block's id and description and nothing else, and the reveal
is compared from that projection. And on a slide with no composition, a
picture behind the still displaced was still counted among what plays, so
the picture beside the words had its clip warned of as shown still; only
what the layout draws counts now. The deck skill's `validate_deck.py`
crashed on a setting too large for a Double, and counted a setting's
characters as code points where Swift counts grapheme clusters; both now
read as core does.

Its third round found that on a slide with no composition, a picture
behind displaced by the still was still sent to an older remote, which
took it as its picture behind and could play its clip; and the reveal was
compared from the projection as core reads it, with the design, not as
that remote does. Both are left out and read so now. On the Mac,
`validate_deck.py` stopped on a still whose name is too long to ask of,
and counted an Indic conjunct, `क्ष`, as two characters where Swift counts
one; Studio let a frameless design's fallback block be removed or recast
while the Mac, drawing the design, showed nothing change.

Its fourth round found that a design-aware remote got the slide itself
only where it had a composition: on a design's slide without one, the
projection's reveal, rewritten for an older remote, was all it had, so it
showed every passage at once while drawing the design. It now gets the
slide wherever the projection differs. On the Mac, `use` gave a frameless
page an empty composition, which the validators warn of, and its note
didn't say to remove a composition the previous design had given the
slide; Studio protected every block naming the still, not only the first,
which is the fallback; and `validate_deck.py` compared a still's path
as written where Swift compares canonically, withheld a title slide's
caption from the still when an image the layout leaves out was there, and
missed UAX #29's Prepend and control rules.

- **A still below Assets passed both validators** (Codex, round 6 on item
  8), though sync carries only files directly in Assets: it drew here and
  was missing on every other device. Both validators now warn of it.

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

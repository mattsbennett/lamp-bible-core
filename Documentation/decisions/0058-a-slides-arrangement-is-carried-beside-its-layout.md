# 0058. A slide's arrangement is carried beside its layout

Status: Accepted, 2026-11-28; its paragraph on the remote's projection is
superseded in part by 0070, under which a passage's citation follows the
stored order and the projection moves nothing, and its "Words only" bullet
in part by 0080, under which a frame holds the still picture the layout
draws beside the words. See also 0105: a comparison goes to a remote with
its marks written in as emphasis and no `variant`, the arranged slide sent
beside its projection included. Built (core: `LampPresentationComposition`,
`LampPresentationSlide.composedPlan`, the canvas's `composedPage`, the
validator's `compositionIssues`, held by `LampPresentationCompositionTests` and
`LampSlideCompositionRenderTests`; `lamp-bible-macos`: the deck skill's
`validate_deck.py`, `render_deck`'s `plain`, held by
`DeckValidatorAgreementTests` and `DeckToolTests`). The owner asked for agents
"completely free to build custom layouts and design schemes"; planned by Fable
(`../SlideCompositionPlan.md`, item 1).

## Context

The deck format named content roles and left all geometry to the renderer
(`LampPresentationDeck.swift:6-7`), and the deck skill told agents not to
invent coordinates or font sizes. An agent could choose from eight layouts and
their variants, and no more. The one way to a slide of its own was to bake the
whole slide, words included, into a background picture. Studio can't edit
words baked that way, nor can they be revealed, lit or checked.

Shipped iPhones read synced decks. A `layout`, block `kind` or `placement` they
don't know fails the whole deck there, which is why a layout's forms were added
as `variant`. A new schema version fails it as well (the validator's version
check).

## Decision

A slide may carry a `composition`: named frames, each a rectangle in fractions
of the slide, with an alignment, an anchor and a prose size. Each block names
its `frame`. The slide still names an ordinary layout, which is what a phone
that doesn't know composition draws.

- **Blocks name their frame, not the other way round.** Studio's Duplicate
  gives every block a new id (`SlideStudioView.swift:1576-1587`). Frames
  listing block ids would dangle on every copy, and the copy would fall back to
  its layout without a word.
- **Tolerant placement.** A text block naming no frame, or one the slide doesn't
  draw, joins the frame of the block before it, else the first. A slide edited
  in Studio, where new blocks name nothing, therefore keeps drawing.
- **A caption credits the picture its layout gives it to,** and is never given
  to another. An unframed caption is the credit of the picture behind an
  arranged slide only where its layout has no picture or chart beside the
  words; where it has one, the caption is that one's and is left out with it.
- **Words only, and nothing but what the arrangement draws.** Frames hold
  titles, subtitles, prose, citations and captions. A composed slide draws
  those and one picture behind them. It doesn't draw a chart or a picture
  beside the words, and draws a figure as its lines. **A composed slide
  carries only what its composition draws:** its layout differs from it in
  arrangement, never in content. Anything else on it is warned of, by both
  validators, and Studio offers no way to add it. Choosing a layout that
  "reads well plain" means choosing its layout and its order, not adding
  content for a phone that draws the layout. The cost: no chart or side
  picture on a composed slide until a frame can hold one (the plan's new,
  unscheduled item).
- **Sizes step down to fit.** A frame starts at its size (14 to 160, default
  48) and steps down by an eighth until its words fit. A title is set at 1.6
  times the step. Words that don't fit even at 14 are cut off at the frame's
  edge, not run into the next frame. The canvas tells how each frame fitted
  its words (`reportsFrames`: the size it set them at, and whether they ran
  past it), and `render_deck` names a frame that was overrun, or that set its
  words small, frame by frame rather than by the slide's median line.
- **Lamp still colours the words.** It reads the picture under them, as on any
  slide. Frame by frame, with a cover behind each frame's words, since 0071.
- **Lenient decoding.** An unknown key is ignored, and a malformed value reads
  as absent, a block's `frame` included. An unknown `align` or `anchor` draws
  the default, and a frame that isn't an object keeps its place in the list. A
  later addition therefore can't stop this build opening a deck. A frame Lamp
  can't draw (unnamed, a second of its name, off the slide) is left out. With
  none left, the slide is drawn by its layout.
- **No composition fault is an error.** The store refuses a deck with errors,
  and Lamp draws what it can of a composition, so the validator only warns. A
  value Lamp read as absent is remembered as unreadable (`unreadable`,
  `$frame.isUnreadable`) only so the warning can be given.
- **One rule, two validators.** The Swift validator reports what the drawing
  does, and the deck skill's Python validator mirrors it, held by
  `DeckValidatorAgreementTests`. Frame names compare as Swift compares
  strings, canonically, so Python normalises them. A composed slide is not
  warned of what only its layout would leave out, and VoiceOver reads it frame
  by frame.
- **`render_deck`'s `plain`** draws every slide by its layout, so an agent can
  see what a phone not yet updated shows.
- **Reveals** go frame by frame in the order the frames are listed, then passage
  by passage and list item by list item. Headings are there from the start; a
  caption in a frame arrives as a passage, and the credit of the picture
  behind is there throughout.
- **A presentation remote is sent a projection.** A shipped phone draws
  `currentSlide` by its layout, reads `currentRevealStep` against that
  layout's plan, and offers its clip's controls once its own plan says the
  clip plays. So an arranged slide goes as its `layoutProjection`: no
  arrangement, and nothing the arrangement leaves out, so its layout draws
  what the Mac does, and its clip is the Mac's by construction. Where its
  layout would leave out words the frames draw (a title slide draws one line
  under its heading), it is sent as a blank slide, which draws every passage,
  and a framed figure goes as its lines. It goes at the
  presenter's step where the two reveal alike; otherwise whole, at the step
  its clip plays once the Mac's does (`LampPresentationRemoteState.sent`).
  `isClipPaused` is always the presenter's. The arranged slide, the next, and
  its own step go beside it (`composedSlide`, `composedNextSlide`,
  `composedRevealStep`) for a remote that draws composition, which shows
  `shownSlide`, `shownNextSlide` and `shownRevealStep`. The iOS remote's
  adopting them is the iOS session's. Held by a property test over the
  combinations an arranged slide can carry, at every step.
- **What a slide draws is asked in one place.** `pictureBehind`,
  `pictureBeside`, `drawsPictureBeside`, `draws`, `wouldDraw`, `credit(of:)`,
  `removingArrangement` and `layoutProjection` answer for an arranged slide
  and a laid-out one alike. Studio, the remote and the validators ask them
  rather than choosing between the two plans.

## What follows

- **Readability is per frame:** an ink and a cover for each frame's words,
  and a backing, a rule and an ink the agent may name (0071).
- **Type is the role's.** Weight, case, spacing and the heading scale are
  fixed until the plan's type tokens. A frame sets only where its words go and
  how large.
- **Studio edits an arranged slide's words and can remove its arrangement,
  but can't change its frames.** Its edits keep the arrangement, since edit
  tracking compares whole slides and a new block joins the frame before it.
  An Arrangement section says the slide is arranged, that pictures go behind
  its words, and offers Remove Arrangement, which takes away the composition
  and every block's frame. On an arranged slide the only place for a picture
  is behind it, Add Chart is unavailable, and a side picture or chart already
  there is said not to be shown. Frame outlines and a Frame menu are the
  plan's item 7.
- **Left, an edge case: a credit long enough to run off the slide.** The
  credit of the picture behind an arranged slide is drawn outside its frames,
  so their fit doesn't measure it, and `render_deck` judges an arranged slide
  cut off by its frames alone (a frame may stand at the slide's edge). It
  takes a credit of many lines; the drawing shows it. Raised by Codex as a P3
  in its tenth round.
- **Left, edge cases from the thirteenth round, where the loop closed:**
  - **A citation was measured bold**, wider than the medium it is drawn at,
    so a frame within a few letters of a long reference could set its words
    a step smaller than it needed. Fixed with type tokens (record 0066): the
    text measure takes a weight, and a citation is measured medium, or in
    the weight its type gives it. (P2)
  - **The first picture added behind an arranged slide with none**, where
    an unframed caption stood in a frame as words, makes that caption the new
    picture's credit, at the slide's foot. It takes a caption used as words on
    a slide with no picture; the caption can be given a frame. (P2)
  - **`render_deck`'s `plain`** refuses a deck whose JSON holds a number too
    large for a double, such as a frame's `x` of `1e400`, which a plain
    drawing would discard anyway. Nobody writes such a number. (P3)
  - **The deck skill's Python validator** stops on a lone escaped surrogate
    (`"\ud800"`) in a frame's string, where Lamp reads it as unreadable. It
    takes JSON no writer of text produces. (P3)
- **Left, from the fourteenth round:**
  - **A comparison on an arranged two-column slide** marks its differences by
    the layout's columns, so where a passage is stored out of its frame's
    order, words the frames share can be marked as different. It takes a
    comparison whose blocks are listed apart from their frames. (P2)
  - **A remote update past its 4 MiB limit** now that the arranged slides go
    beside their projections: it takes megabytes of speaker notes, and the
    update is dropped as one too large was before. (P2)
  - **Studio's question about a replaced picture's credit** says "this
    slide" though the author may have moved to another while a video was
    being prepared. (P3)
- **Left, from the fifteenth round:** a frame holding two quotations from
  two sources and one citation after both isn't warned of the shared
  citation, as a laid-out slide is. Advice only, and rare. (P3)
- **Left: on a shipped phone, a caption framed over a picture behind the
  slide** is drawn as that picture's credit, at its foot, since the layout
  takes it so. `render_deck`'s `plain` shows it.
- **A figure in a frame is drawn as text.** A timeline's widths are worked out
  against a layout's page, not a frame's.
- **A frame's type is its design size exactly,** with no floor and no Dynamic
  Type. Layouts raise type to a floor on a small canvas, but a frame sized for
  its words in design units would then cut them off on a phone. On a small
  canvas a composed slide is the same slide, smaller. So too in the phone
  remote's preview of the current slide: a frame at its default 48 units
  reads there about as a laid-out slide's floored type does, and one set at
  the smallest, 14, is about 3 points across a phone. Left so (asked by the
  iOS session): the preview is of what the room sees, a floor would overrun
  the frames it was sized for, and the presenter reads their notes.
- **Media is what the slide draws.** A composed slide plays and is validated
  for the picture behind it alone. Slide Studio adds a new picture or video to
  a composed slide behind it, where it is seen; a still added where a still
  is already drawn takes its place, on any slide, with its own description,
  and Studio shows the author the old picture's credit to check, as it does
  when a video or clip takes a picture's place. A missing
  file the composed slide leaves out is said to matter only where the layout
  draws the picture.
- **Left, an edge case: a still added behind a slide whose picture plays a
  video or clip** is added as a second picture, and not drawn. Replacing the
  still would leave it out of step with its video, and replacing both would
  drop the video unasked. Seen only on choosing Add Image on such a slide;
  the block list shows the second picture. Raised by Codex as a P2 in its
  fourth round, for the still case, which is fixed.
- **Left, an edge case: a frame number too small for a double,** such as
  `1e-500`, reads as 0 in the deck skill's Python validator and as
  unreadable in Lamp. It is not a number anyone writes. Raised by Codex as a
  P3 in its fourth round.
- **A frame is placed from the slide's left** in a right-to-left setting too,
  since it was placed against the picture. Inside it the reading direction is
  kept: leading is the right, right to left, and a list's markers stand there.
- **Words a frame cuts off are not read under** when Lamp chooses their colour
  and cover.
- **Fitted across as well as down.** `ViewThatFits` judges height alone, so a
  frame offers it only the sizes at which its widest word, and a list's
  marker, fit across: each word measured with CoreText in the face and
  weight it is set in. A word wider than the frame even at the smallest is
  cut, and the frame said to overrun. Raised by Codex in its second round
  and again, with a list's marker, in its seventh; a half-em a letter, the
  first estimate, turned away sizes that fit (its eighth).
- **Not this change's:** the deck skill's Python validator has never said, as
  Swift does, that a `stepwise` slide with one part arrives whole. Codex
  raised it for a composed slide in its third round (P3); it is the same for
  every slide, and is left as it was.
- **Positions are fractions of the slide, and sizes are design units on its
  900-unit height.** So a composition made for 16:9 is drawn on 4:3 with its
  frames narrower and the same type re-wrapped, stepping down where it no
  longer fits. It is the author's to check.

## Rejected

- **A `custom` layout:** every shipped app fails to open the deck.
- **Coordinates on blocks:** each block would carry its own rectangle, and two
  blocks meant to read as one passage would be placed and sized apart.
- **Frames listing block ids:** see Duplicate above.
- **New `placement` values:** an enum a shipped phone fails on.
- **The renderer placing words where a picture is calm, by itself:** an
  arrangement on the slide can be seen, edited and reviewed. A video can't be
  read before it plays, and two devices could place the same words apart.
- **Sending a shipped remote the arranged slide with a patched step** (rounds
  5 to 7): the layout's last step where the two reveal apart, then no clip
  state until the clip plays. Each fix exposed the next mismatch, a side-only
  clip offered for pausing among them, since the phone reasons about a
  different slide from the one the Mac presents. Replaced by the projection.
- **A side picture carried for older phones:** a picture the presenter's
  phone shows and the room never sees.
- **A credit rule of the arrangement's own,** the first unframed caption
  whatever the layout gave it to: adding an arrangement, or a first picture
  behind it, could credit a picture to the wrong creator.
- **Patching each Studio affordance in turn** (rounds 3 to 8): each chose a
  plan for itself, and the next one chose differently. Replaced by asking
  core.

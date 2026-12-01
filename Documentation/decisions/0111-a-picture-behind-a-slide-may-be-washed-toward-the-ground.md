# 0111. A picture behind a slide may be washed toward the ground

Status: Accepted, 2026-12-01. Core: `LampPresentationBlock.wash` and
`drawnWash`; `LampPresentationBackdrop.washed(toward:by:)`, `Wash`, and
`greys(in:)` and `washedRange(of:)` under a wash; the survey's
`washedGreys`; the validator's `washIssue`; the canvas's `backdropWash`
and `washed(_:)`, and `BackdropLook.wash`. Held by
`LampPresentationWashTests`, `LampPresentationWashKeyTests`, the washed rows
and wash tests of `LampSlideSurfaceAgreementTests`, the shipped-phone tests
of `LampPresentationCompositionTests` and
`LampPresentationFrameReadabilityTests`, and the validator's pin.
`lamp-bible-macos`: `validate_deck.py`'s `wash_issue` (d2d61d57, held by
`DeckValidatorAgreementTests`), `LampWashSolve` and `survey_backdrop`'s
`wash` (c621ddd0, held by `DeckToolTests`), `LampStudioWash` and Studio's
Wash slider and Least button (a404494d, held by `StudioWashTests`), and
the golden deck's re-count (4f56b0de). Item 5 of the slide design layer plan
(`../SlideDesignLayerPlan.md`); planned by Fable, its video bounds
corrected twice in review, and four more faults found by Codex's first
round, three by its second and two again by its third (**Wrong first**).

## Context

The golden deck (library deck 3583373A) was built by agents who darkened
its pictures and its video offline with ffmpeg, so the words could sit on
the picture with no cover. The owner dislikes covers on title and video
slides. Lamp darkened only as a cover behind the words, and a darkened file
was a fact no one reviewing the deck could see or undo.

## Decision

**A picture behind a slide may carry `wash`, from 0 to 1: the deck
theme's ground laid over the whole picture at that amount.**

```json
{ "kind": "image", "placement": "background", "assetPath": "Assets/sea.jpg", "wash": 0.4 }
```

- **On the block,** beside `tint`, `focus` and `videoRange`, and read only
  on the picture behind (`drawnWash`: an image with `placement:
  background`, a value more than 0 and no more than 1). A new lenient key,
  not a `tint` value: `tint` is a strict enum, and a new case would stop a
  deck opening on a shipped phone.
- **Toward the deck theme's ground** (`readingTheme.backgroundColor`), the
  ground the words' two inks are chosen between, mixed in sRGB as a cover
  is (`LampPresentationColor.under`). The order is tint, then wash, then
  cover.
- **Stills, loops and file clips** wash alike. A clip streamed from YouTube
  or Vimeo plays over its poster unwashed, as it plays untinted, so only the
  poster is washed and its greys are judged unwashed
  (`BackdropLook.movesTinted`).
- **Drawn in one place.** The canvas's `washed(_:)` lays the ground over the
  picture inside `focusedFill`, so the still, both softened copies under the
  words and a video's frames all pass through it; a clip with no still is
  washed by the same function. Thumbnails, the presenter, PDF, Studio and
  the remote draw through the canvas.
- **Judged in one place.** `LampPresentationAssetImageCache.backdrop`
  washes the cached reading (`washed(toward:by:)`), choosing each cell's
  darkest and lightest again from its samples washed: the sampler keeps all
  nine of a cell's, as three bytes each, about 390 KB a reading beside its
  cells' 690 KB. The treatment cache's key carries the wash; the 64-entry
  backdrop cache doesn't, so a wash changed in Studio reads no file again,
  and the last 16 washed readings are kept apart.
- **A file played with no still** is judged over the ground drawn until its
  first frame and the greys it may show, in its tint and wash
  (`BackdropLook.posterless`), so its words are chosen for what is drawn.
  Where the picture behind is read from is a type,
  `LampPresentationBackdropSource`: a still, from its file, or a played
  file with no still, which names the movie found by the slide's own
  resolver and is never opened, so it can't reach the still's loader or the
  sampler. It is taken wherever no still can be drawn, a still that won't
  decode as much as a missing one. Only a file Lamp plays counts: a
  `.webm` loop never plays, so with its still missing there is no picture
  to judge. The survey reads it
  as the canvas does.
- **Warned of, never an error.** Both validators warn of a wash that isn't
  a number (a true or false included), one outside 0 to 1, which is drawn
  as none, and one on a block that isn't the picture behind. The check is
  `washIssue`, a frame of its own, asking the block's fields alone, to keep
  `blockIssues` small (record 0100).
- **Judged once, in core.** A frame's words are judged by
  `LampPresentationBackdrop.judge(_:theme:)` from a `LampPresentationFrameAsk`
  (where they fall at each moment, what a video may show, the look asked
  with and without the slide's colour), which the canvas's `look` builds and
  reports. Whether they are uncovered in their own ink is its rule too: the
  ink the frame names, else the slide's colour or the deck's foreground.
- **Solved, not guessed.** `survey_backdrop` reports the washes at which the
  slide's words need no cover (record 0078, amended): the slide is drawn
  once, which lays its words out (a wash never moves them) and reports each
  frame's ask; the judge is then asked at every hundredth over the reading
  washed (`LampPresentationWashReading`), off the main actor; and the least
  that passes is drawn to confirm it. Only the cells under the asks' words,
  at every moment, are washed for the scan, since the judge reads no
  other, and the hundredths are judged side by side: judging, not washing,
  was the time, and the golden deck's slowest slide, one its layout draws,
  took 1.40 s judged a hundredth at a time and 0.30 s side by side (its
  median slide 0.37 s and 0.095 s), measured optimised on a quiet Mac. It
  reports the windows, a narrow one flagged. How the canvas
  judged a slide is said outright (`LampPresentationSlideJudgement`): each
  frame's ask, or its layout's, or `unreadable` where the picture or a
  frame's words over it couldn't be judged, never an empty list for that.
  A confirmation that isn't judged makes the answer `unreadable`, and
  Studio and the survey leave the wash alone; a slide with nothing a wash
  could clear passes every wash, unjudged.

## What follows

- **Shipped phones ignore the key.** They draw the picture unwashed under
  their own cover, judged by their own judge, so their words still read;
  nothing functional differs, unlike record 0105's step counts, and nothing
  is baked into the remote's projection. A deck that needs old phones to
  look like the Mac still has a darkened file to reach for.
- **A ranged video under a wash** is judged by two bounds on what its
  colours wash to (record 0072, amended): see `greys(in:)`.
- **What is drawn under the words is what was judged.** The agreement
  test's washed rows (a still, a duotone, a ranged video and a drift, on a
  frame and on a layout) read back no disagreement, over its five pictures
  and grey and blue stripes under a pale wash.
- **One compositing group.** The softened copies are blurred with
  `.blur(opaque:)`; with the wash as a plain overlay, that blur drew the
  ground alone under the words. `washed(_:)` composites the picture and its
  wash into one layer first.

## Wrong first

- **The bottom of a washed range was "washed black".** The plan held that,
  since a saturated colour washes darker than its grey toward a pale ground,
  no grey bound holds there, and judged every range down to black washed.
  That broke monotonicity on pale grounds: Parchment's ink over a range of
  0.7 to 1 read with no cover unwashed, and needed cover at every wash from
  0.01 to 0.5. It was caught before building, checking the plan's claims
  against its own required test ("more wash never raises the ink's need")
  over the colour arithmetic. A bound does hold, on luminance: each
  channel's washed luminance lies above a line from washed black, so a
  colour at least as light as the range's bottom washes to at least washed
  black's luminance plus the least channel's slope times that bottom's
  (`Wash.leastLuminance(atLeast:)`). It is tight at pure blue toward white,
  and is the range's own bottom at no wash.
- **The line was first each channel's chord.** Below linear 0.003 a
  channel's washed luminance is convex, not concave, so the chord fails
  there, by up to 3e-5 at a white ground, a wash of 0.02 and near-black
  channels (Fable, in review). Each channel takes the lesser of its chord's
  slope and its slope at black. On a lattice dense in sRGB's toe (8-bit 0
  to 14, and sixteenths, a channel) over six grounds, nothing falls below it
  but a residue of under a millionth at sRGB's piecewise join; tested at
  1e-6.
- **The top was uncapped.** The grey at the range's top washed toward the
  neutral grey of the ground's lightest channel bounds every colour no
  lighter, but past white washed toward the ground itself it bounds nothing
  more. Uncapped, a range of 0 to 1 asked a wash of 0.67 of the golden
  deck's theme where no range at all asks 0.63, breaking record 0072's rule
  that a narrower range never asks more. Capped at white washed toward the
  ground, it asks 0.63.
- **A cell's two extremes were washed, not its samples.** The plan named
  the risk: a wash mixes in sRGB, so it can reorder a cell's samples by
  luminance. Codex's first round showed it: under a 30% white wash pure
  blue falls below a 25% grey that was darker, and black words read 4.83:1
  over the grey washed but 3.80:1 over the blue. The agreement test's
  pictures held no such cell, so it read back no disagreement, and stripes
  of grey and blue under a pale wash, added to it, hold none either: the
  softening mixes any cell finer than the blur. A test now compares a
  washed reading with the reading of the washed picture, cell by cell,
  over a checker of grey, blue and white. The plan's fallback
  was to keep the samples or to wash in the sampler's bitmap, a reading a
  wash; the samples are kept, as bytes, so the reading is still made once.
- **The top was the grey washed, near black too.** Its bound holds where
  each channel's washed luminance is concave in its linear light, and in
  sRGB's toe it is convex: `#001112`, just under the first step, washes
  under a 3% white wash to 0.0846 as a grey, past that step's 0.0839
  (Codex, round 1). The top is now the function's least concave majorant,
  a line from black to its tangent point and the function above that,
  which nothing on a toe-dense lattice exceeds.
- **A loop with no still was judged as no picture.** Its words were chosen
  for the plain ground while its washed frames played behind them: a white
  clip with dark words, washed wholly to a dark ground, drew black on
  black (Codex, round 1). It is now judged as above.
- **The solve halved from a fail at 1.** Whether a slide passes need not
  rise with the wash: light words over grey, which a dark wash clears, beside
  dark words over white, which it buries, pass at 0.40 and fail at 0 and 1,
  where halving found none (Codex, round 1). It scans instead, 25 drawings
  at most.
- **The scan was of twentieths.** Codex's second round found windows two
  hundredths wide: light and dark words over two greys pass only from 0.21
  to 0.23 on Lamp Dark, and white and black words over near-white and white
  under a black wash only at 0.53 and 0.54. Searching renders would always
  step over some window, so the judge was lifted into core and is asked at
  every hundredth, the render kept only to confirm.
- **The solve's own rule for "its own ink"** turned down the deck's
  foreground where a slide colour that doesn't read was given way (Codex,
  round 2); one rule, the judge's, now says it.
- **The posterless reading went by the movie's name,** so the canvas's still
  loader read the movie whole, and the survey, needing a still, refused the
  slide the canvas drew (Codex, round 2). Its first fix named a place
  beside the movie, `.lamp-posterless`, which still reached the still's
  loader and the sampler, would have opened a real file there, and went
  round the resolver's containment; and any loop judged so, a `.webm`
  Lamp won't play among them (Codex, round 3). A source type now makes a
  posterless read of a file unrepresentable.
- **Silence read as a pass.** A slide its layout draws whose picture
  couldn't be judged reported no asks, and a solve read the empty list as
  passing; a confirmation drawn after the picture went did too (Codex,
  round 3). The slide's judgement is now `judged` or `unreadable`, and only
  a judged confirmation is taken.
- **Four edges of the solve** (Codex, round 4): a still that exists but
  won't decode was taken as the still, so a loop over it was judged on the
  bare ground; the judgement cache keyed words by bounds rounded to a
  thousandth, so two sets of words either side of a sampler cell's edge
  could share a verdict; a picture replaced during a solve was confirmed
  with the old picture's answer; and in a draft a title sharing the
  picture's ID took the wash. The still must decode, the key is the exact
  bounds, a reading carries the revision it read (`identity`) and a
  replaced one is solved once more, and the picture washed is the one the
  plan draws.
- **Unsampled extremes kept their order washed.** A backdrop made from
  cells alone, with no samples, could hold a darkest lighter than its
  lightest after a wash (Codex, round 3); the two washed are ordered
  again.
- **The plan's figures** were of white itself washed, not of the bound: a
  top of 0.5 asks 0.20, not 0.18, and a saturated colour washes up to 0.142
  luminance darker than its grey, not 0.13.

## Rejected

- **Mixing in linear light.** SwiftUI can't lay an overlay in linear light,
  and every formula the judge uses is sRGB, as a cover's is.
- **Baking the wash:** into a file, which is what the golden deck's agents
  did and can't be reviewed or undone, or into the remote's projection, a
  second copy of the picture to keep in step.
- **A `tint` value,** above.
- **Lamp darkening automatically at draw time,** the plan's own rejection:
  a stored wash can be seen and reviewed, and no two devices can disagree
  about it.

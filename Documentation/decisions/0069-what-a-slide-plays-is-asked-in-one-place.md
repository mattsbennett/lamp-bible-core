# 0069. What a slide plays is asked in one place

Status: Accepted, 2026-11-28. Built (core: `LampPresentationSlide.playback(locate:exists:)`,
`LampPresentationSlidePlayback`, the canvas's `playing` and `clipToPlay`, held by
`LampPresentationSlidePlaybackTests`; `lamp-bible-macos`: Slide Studio's
`placing(_:on:locate:exists:)`, held by `SlideStudioCompositionTests` and
`SlideStudioMoviePlacementTests`). Extends 0058's "what a slide draws is asked
in one place". Planned by Fable after five Codex rounds each found a fault in
Studio's movie placement. Amended 2026-11-30 by the slide composition plan's
item 8, step 3: an arranged slide plays the picture a frame holds, where it
is drawn (**Decision**, "Asked of what the slide draws"; held by the held
rows of `LampPresentationSlidePlaybackTests`, the held clip's tests in
`LampPresentationHeldPictureTests` and the remote property test in
`LampPresentationCompositionTests`).

## Context

Studio chose where a new movie went by reading the pictures already on the
slide: whether the one beside the words played a clip, or a loop in a format
Lamp plays, on a picture with no clip. Each rule copied one the canvas
applies when it plays, and each round of review found one it had copied
wrong or not at all: an unplayable clip beside a playable loop, a loop
behind whose file is missing, an arranged slide. The canvas's rules lived in
two private properties no one else could ask.

## Decision

- **Core says what a slide plays.** `playback(locate:exists:)` returns the
  slide's clip and its loop, each with its picture's id and its file, by the
  canvas's rules unchanged: the clip is `playedClip`'s, which stays blind to
  files so a reveal counts its steps alike on a remote holding other files,
  and plays nothing where its file is missing; the loop is the picture
  behind's, else the one beside the words (none on an arranged slide),
  passing over a picture with any clip or a loop in a format Lamp doesn't
  play, and stopping, playing none, where a playable loop's file is missing.
  (None on an arranged slide until the amendment below.)
- **Asked of what the slide draws** (amended 2026-11-30). The clip and the
  loop are chosen from `[pictureBehind, pictureBeside]` on every slide,
  where an arranged one had asked the picture behind alone: the picture
  beside an arranged slide's words is the one a frame holds (0080), so a
  held picture plays exactly where it is drawn, and one no frame holds
  plays nowhere. The validator's one video and one clip a slide asks the
  same two, the picture behind's first, and so does the deck skill's,
  each counting as a loop only what `playback` loops
  (`LampPresentationBlock.playableLoop`: no clip, a video Lamp plays). A
  held picture with a video or clip is held as a still one is: 0080's
  `moving` refusal is no longer produced, its case kept only until the
  Mac stops naming it. Readability judges nothing new, since no words
  lie over a held picture; `movingTones` stays the picture behind's.
- **The canvas plays by it,** keeping only its own gates: whether the slide
  is presented, and Reduce Motion.
- **Studio judges the slide it would make,** not the pictures there. It
  tries the new movie behind the slide, beside its words, then in place of
  the picture beside them or behind, and takes the first whose slide draws
  the new picture, plays its movie, and stops no movie that was playing but
  the one it replaces. On an image slide, whose picture is the slide, it is
  never put behind. Where none passes, the first that draws it.

## What follows

- A new rule in what the canvas plays reaches Studio by itself.
- A still is still placed as before (`placement(for:on:)`, `stillTaking`):
  it plays nothing, so only what it draws decides.
- Since the amendment, Studio's `placing` puts a new movie in a held
  still's place, in its frame, as on a laid-out slide, before the picture
  behind's, with no change of its own: it judges by `playback`.

## Rejected

- **Patching Studio's copies of the rules** (five rounds): each fix exposed
  a rule copied apart from the canvas's.
- **Making `playedClip` look at files:** a remote holding other files would
  count a slide's steps differently from the presenter.

# 0072. A video carries the greys it shows

Status: Accepted, 2026-11-28; built in two halves. The first: the model,
the measure, the writers, both validators, and a still-only
`render_animation` (core: `LampPresentationVideoRange`,
`LampPresentationBlock.movingFile` and `movingTones`,
`LampPresentationToneMeter`, the validator's `videoRangeIssue`, held by
`LampPresentationVideoRangeTests` and `LampPresentationToneMeterTests`;
`lamp-bible-macos`: `LampVideoPreparation.videoRange(of:)`,
`LampAnimationRenderer`'s range and `renderStill`, `render_animation`,
`prepare_video` and Studio's Choose Video, held by
`DeckValidatorAgreementTests` and `LampAnimationRendererTests`). The second,
on readability's surface (record 0071), judges the words against the range
(core: `LampPresentationBackdrop.greys(in:)` and `GreyTint`, `treatment` and
`contrast(of:in:…)` taking `tones`, the canvas's `movingTones`; held by
`LampPresentationMovingTonesTests` and the ranged video rows and loop tests
of `LampSlideSurfaceAgreementTests`). Planned by Fable
(`../SlideCompositionPlan.md`, item 6). Amended 2026-11-29, the deck
owner's ruling: a video whose file isn't on the device is judged as the
still it shows (**What follows**, "Judged as drawn"). Amended 2026-12-01,
record 0111: a range under a wash (**What follows**, "Under a wash").

## Context

Lamp can't see a video's frames before they play, so the words over one are
judged against every grey from black to white (`overAnything`), whatever the
video shows. A video of a dim sea is covered as if it might flash white,
which hides most of the picture to guard against what never comes. The
deck's tools make every video Lamp plays from a file, and so can look at
every frame of it once, as it is made.

## Decision

**A picture's block carries `videoRange`: the greys its loop or file clip
shows, measured, and the size of the file measured.**

```json
"videoRange": { "low": 0.18, "high": 0.62, "bytes": 18234567 }
```

- **Measured from every pixel, before any softening.** Lamp reads a picture
  behind words softened and in cells, and a slide may show a small part of
  it, cropped to the slide's shape and closed in by a drift; the smaller the
  part, the less a spot in it is smoothed away. So the range is not read
  through the backdrop sampler, but from every pixel of every frame, at the
  video's own size (`LampPresentationToneMeter`). Softening and cells mix
  pixels in sRGB as written, not in light, so a mix is never lighter than
  its lightest pixel, which is the top; but it can be darker than every
  pixel (red `#FF0000` and green `#009400`, each a mid grey, mix half and
  half to 0.34). So the floor is the darkest any mix of the colours seen
  could be, bounded from below: luminance is convex in written sRGB, and
  Frank and Wolfe's method finds, from the colours alone, a bound beneath
  every mix of them.
  `low` and `high` are grey levels, as sRGB writes a grey, widened by one of
  the eighteen steps Lamp judges an unknown video in, so a frame between
  those measured, or one encoded a little apart from what was drawn, still
  falls inside.
- **Read from the file made, every frame or at a fixed rate.**
  `render_animation` reads back every frame of the video it encoded;
  `prepare_video`, and Studio's Choose Video, sample the file at two frames
  a second, from its first frame to its last
  (`LampVideoPreparation.videoRange(of:)`). Never from what was drawn into
  it: an encoded video decodes lighter or darker than the pictures it was
  made from, and a page's greys of 0.2 to 0.4, measured as drawn, came back
  from the video at 0.26 to 0.46, outside the range (found by
  `LampAnimationRendererTests`).
- **Written where a video is chosen.** `render_animation` and
  `prepare_video` report it and name it in their `use`; Choose Video writes
  it, Studio's placing of a new movie carries it, and Remove Video, Remove
  Clip and a streamed clip clear it.
- **`bytes` ties it to the file.** A range whose file is now another size is
  not trusted (`movingTones(fileBytes:)` reads it as anything), and both
  validators say so.
- **`movingTones`** says what a picture may show while it moves: nil where it
  doesn't, `.range` where its range is readable and it plays a file
  (`movingFile`: a picture's clip in the deck's folder, or its loop where
  Lamp plays it), `.any` otherwise, a streamed clip included. Whether the file is still the one
  measured is `movingTones(fileBytes:)`.
- **Lenient.** A range that isn't an object reads as none
  (`$videoRange.isUnreadable`), and a value of the wrong shape as absent; a
  block with no range writes no key. Both validators warn, never err, of a
  range Lamp can't read, one out of order or past 0 to 1, one lacking
  `bytes` or with a count that isn't a whole number a 64-bit count holds,
  one unused on a block that plays no such file, and a stale `bytes`.
- **A still from a page.** `render_animation` with `still: true` and `at`
  draws the page once, at that time, and writes a fingerprinted JPEG alone,
  no video: a picture made the way an animation is.

## What follows

- **The range is the whole picture's,** every part of every frame, not the
  part under the words. A video with black and white anywhere in it gains
  nothing, however calm the words' corner is.
- **The words are judged against the range's greys.** `treatment` and
  `contrast(of:in:…)` take the picture's `movingTones` in place of a flag
  for "anything": nil for a still, `.any` for every grey, `.range` for the
  greys measured. The canvas asks `movingTones(fileBytes:)` with the size of
  the file it plays, found as the picture's own file is, so a stale `bytes`
  is judged against every grey; the treatment cache's key carries the tones.
- **Judged as drawn** (amended 2026-11-29). A video whose file isn't on
  the device plays nothing, and the canvas draws the still, so the words
  are judged on the still, as any picture's, and its range is set aside
  with the file (`movingTones(locate:exists:size:)`, found as
  `LampPresentationSlide.playback` finds it, a file clip's alike). Before,
  a missing file read as one of unknown size, every grey: a phone without
  a deck's large video laid a cream plate at 0.68 under dark ink over a
  still that never rises past luminance 0.08, where the Mac, with the
  file, drew light ink uncovered. A file that is there but of another
  size, or whose size can't be read, is still every grey; a streamed clip,
  which plays without a file, too.
- **Snapped outward to Lamp's eighteen steps.** `greys(in:)` judges the
  steps from the one at or below `low` to the one at or above `high`, not
  `low` and `high` themselves: a narrower range then only ever drops a grey
  judged, so it never asks more cover, nor lowers the contrast an ink keeps
  at a given cover. A range of 0 to 1 is the nineteen greys judged before.
- **A video measured at two frames a second** can miss a flash shorter than
  half a second; the widening step covers what was drawn near those
  measured, not what wasn't. `render_animation`, which draws every frame,
  misses nothing.
- **A tinted picture sets its range aside.** The range is of the file as
  made, and a tint moves colours of one grey apart: pure red measures a mid
  grey and desaturates in a duotone to a dark one, where the words would
  fall to about 3.4:1 (Codex). Measuring through the tint would mean a range
  per tint and theme, so a tinted picture is judged against every grey as
  its tint draws them (`GreyTint`: a duotone's ramp from its dark end to its
  light, a muted picture's wash of the ground), the same filter that draws
  the video. A clip streamed from YouTube or Vimeo plays untinted over its
  tinted poster, so its greys are untinted (`BackdropLook.movesTinted`).
- **A range holds only where nothing is laid over the picture.** A cover
  mixes with each colour in sRGB as written, and a saturated colour mixes
  away from the grey of its own luminance, so the range's greys under a
  cover don't bound what a frame becomes. Parchment's ink on a `#00C000`
  backing over a loop of `#919191` and magenta was judged at 5.16:1 and
  drew 4.16:1 on the magenta frame (Codex). Codex proposed reading the range
  only under a scrim without colour, but a white veil does it too: black
  words over a still of `#4C4C4C`, the grey pure blue measures, take a 30%
  white veil, under which the blue frame reaches only about 3.8:1. So a
  moving moment is judged over its range where the words need no cover,
  and over every grey wherever one is laid (`treatment`, `contrast(of:in:…)`
  and the survey alike), a cover a shade or a floor lays however little the
  words need included (`movingNeed`): black words over magenta read
  uncovered, and under a 35% green floor fell to about 3.6:1 (Codex). The range still does its work where it matters
  most: white words over a dark loop, or dark over a pale one, with
  nothing behind them.
- **Under a wash** (amended 2026-12-01, record 0111). A wash is laid over
  the picture, yet a range still bounds what its colours wash to, from two
  bounds on luminance rather than on greys. The bottom: a colour at least
  as light as the range's bottom washes to at least washed black's
  luminance plus the least channel's slope times that bottom's luminance,
  each channel's slope the lesser of its chord's and its slope at black
  (`Wash.leastLuminance(atLeast:)`). The top: each channel mixed toward the
  neutral grey of the ground's lightest channel, its washed luminance taken
  at its least concave majorant (a line from black to its tangent point,
  then the curve), at the range top's luminance, and never past white
  washed toward the ground (`Wash.lightest(atMost:)`). Each of
  the eighteen steps is then a cell from the one to the other, so a
  narrower range still only drops steps, and at no wash the range is the
  one judged before. Under a cover too, every grey is washed before it is
  covered. Neither bound is the grey washed: a saturated colour washes up to
  0.142 luminance darker than its grey toward a pale ground. Record 0111
  says how each was found wrong first.
- **No range for a video that is see-through.** The frames are measured on
  black with their alpha set aside, but the canvas draws a see-through video
  over the slide's ground, which shows through: a dark `.mov` with clear
  parts would measure dark while light ground lay under white words. So
  `LampVideoPreparation.videoRange(of:)`, which `render_animation`,
  `prepare_video` and Studio's Choose Video all measure with, writes none
  where the track says its pictures carry alpha (an alpha channel, or
  ProRes 4444's 32 bits a pixel), and the words over it are judged against
  every grey. `prepare_video` lays a see-through source on black, so what it
  writes carries none and is measured; `render_animation` writes only
  opaque frames; a see-through file Choose Video keeps as it is gets no
  range.
- **A forced cover's search starts where the words need none.** A shade's
  or floor's cover is raised from `leastScrim`'s answer, which is 0 where the
  words read on the picture uncovered, and a cover can lower the contrast
  of an ink between the grounds. The trigger: a mid-grey ink, such as
  `#757575`, over a near-black duotone, which passes uncovered but falls to
  about 3.4:1 under the default 14% shade; Lamp then rejects the ink where
  about 99% would pass (Codex). It stays: it needs an author's mid-grey ink
  on a picture dark enough to read uncovered, the same contrived mid-grey as
  the edges recorded above; the failure is a rejection, never a short
  contrast drawn; and finding the high cover would mean searching every
  cover rather than raising from the least.
- **Only from 0 to 1.** A range a caller passes past 0 to 1, or not finite,
  is every grey, as no range is.
- **Only the size is checked.** A file replaced by another of the same size
  keeps a range not its own; the tools write a new range with every file
  they make, and the deck's reference says to measure again on replacing one.
- **A range per region or per frame:** the words' frames move with an
  arrangement Studio may change, and a per-frame record is the video again.
  The whole picture's range is one fact that holds for any arrangement.
- **Measuring at the canvas:** a video can't be read before it plays, and two
  devices could measure differently. The range is measured once, where the
  file is made, and carried.
- **A hash of the file in place of `bytes`:** a size is cheap to read on every
  validation, and a re-encode that keeps the size and changes the picture is
  the tools' own, which write a new range.

# 0072. A video carries the greys it shows

Status: Accepted in part, 2026-11-28. Its first half is built: the model,
the measure, the writers, both validators, and a still-only
`render_animation` (core: `LampPresentationVideoRange`,
`LampPresentationBlock.movingFile` and `movingTones`,
`LampPresentationToneMeter`, the validator's `videoRangeIssue`, held by
`LampPresentationVideoRangeTests` and `LampPresentationToneMeterTests`;
`lamp-bible-macos`: `LampVideoPreparation.videoRange(of:)`,
`LampAnimationRenderer`'s range and `renderStill`, `render_animation`,
`prepare_video` and Studio's Choose Video, held by
`DeckValidatorAgreementTests` and `LampAnimationRendererTests`). Its second
half, judging the words against the range, waits on readability's surface
(record 0071). Planned by Fable (`../SlideCompositionPlan.md`, item 6).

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
- **Nothing narrows the cover yet.** The canvas still judges a video
  against every grey; `treatment` taking the range, `everyGrey` becoming the
  range's greys through the picture's tint, the cache key carrying it, and
  the canvas's four `video != nil || clip != nil` asking `movingTones` are
  this record's second half, after readability's surface (0071).
- **A video measured at two frames a second** can miss a flash shorter than
  half a second; the widening step covers what was drawn near those
  measured, not what wasn't. `render_animation`, which draws every frame,
  misses nothing.
- **A tint applies after the measure.** The range is of the file as made;
  the second half reads it through the picture's tint.

## Rejected

- **A range per region or per frame:** the words' frames move with an
  arrangement Studio may change, and a per-frame record is the video again.
  The whole picture's range is one fact that holds for any arrangement.
- **Measuring at the canvas:** a video can't be read before it plays, and two
  devices could measure differently. The range is measured once, where the
  file is made, and carried.
- **A hash of the file in place of `bytes`:** a size is cheap to read on every
  validation, and a re-encode that keeps the size and changes the picture is
  the tools' own, which write a new range.

# 0106. An overlapping cover is warned of where it is always laid, and noted where it was drawn

Status: Accepted, 2026-11-30. Built (core:
`LampPresentationFrame.asksForCover`, the validator's `compositionIssues`,
held by `LampPresentationFrameReadabilityTests`; `lamp-bible-macos`: the
deck skill's `validate_deck.py`, held by `DeckValidatorAgreementTests`, and
`render_deck`'s overlapping-cover note, held by `DeckToolTests`). The slide
design layer plan's loosening 6 (`../SlideDesignLayerPlan.md`). Supersedes
in part 0071's warning of "any frame over a picture".

## Context

A frame's cover is kept within its own frame (0071), but a frame laid over
another can still put its cover under that frame's words. Both validators
warned of every drawn frame that overlapped another where it had a
backing, or stood over a picture at all, since there Lamp lays its own
cover.

Lamp's own cover (`auto`) is laid only where the words need it, and how
much they need is known only once the picture under them is measured. On
one slide of the owner's golden deck (library deck 3583373A) the warning
fired 21 times, and no cover was drawn under any of those frames.

## Decision

- **The validator warns only of a frame whose backing always lays a
  cover:** a `shade`, a `plate`, or an `opacity` above 0, the floor under
  Lamp's own (`asksForCover`). It does so over a picture or not, as before
  for a backing. A frame with no backing, an `auto` one, an `opacity` of 0
  or an unknown form is left to the drawing.
- **`render_deck` says where a cover Lamp laid of itself overlaps another
  frame:** a frame whose drawn cover rounds to at least 1%, whose backing
  doesn't ask for one, and which overlaps another drawn frame. It names
  both frames and the cover, and says to move them apart or put the words
  where they need none. A frame that asks for a cover is the validator's
  to warn of, so it isn't said twice.
- **The message changed** to say what is warned of: "This frame's backing
  always lays a cover, which overlaps frame '…' and can lie under its
  words; keep a frame with a shade, a plate or an opacity clear of the
  others." The pin test's file changed on that line, and lost the line for
  a frame with no backing over the picture.

## What follows

- **The note reads the cover `render_deck` drew,** the cover it reports in
  `frames`, so it says what the agent can see in the drawing.
- **A shade on a plain ground is still warned of,** though Lamp draws a
  shade only over a picture (0071). It takes a shade where there is no
  picture, which covers nothing, laid over another frame.
- **A frame with a floor but no words to draw is still warned of.** The
  validator already says such a frame draws nothing.

## Rejected

- **Warning of an automatic cover from the validator's own measure of the
  picture:** the validator doesn't read pictures, and the Python validator
  can't. The drawing already measures them.
- **No warning at all, leaving every overlap to `render_deck`:** a shade or
  a plate is laid whatever the picture, so it can be warned of before
  anything is drawn, and the agent sees it at once.

# 0084. Studio offers a picture only the choices that keep what the slide draws

Status: Accepted, 2026-11-29. Built (`lamp-bible-macos`:
`SlideStudioPictureChoices`, its `lost(from:to:)`, `offers(for:on:)`,
`reason(for:on:)` and `attaching(_:to:)`, read by `SlideStudioView`'s picture
rows, its two video imports and its movie `placing`, held by
`SlideStudioPictureChoicesTests`). Extends 0069: what a slide plays was
asked in one place; what a Studio choice would leave the slide drawing now
is too. Planned by Fable after three Codex rounds on 0080 each found a
Studio edit that left a held picture undrawn.

## Context

0080 let a frame hold the picture a layout draws beside the words, where
nothing else can lie over it and it plays no video or clip. Studio's
controls on a picture's row were written for what a slide draws now
(`pictureBeside`, `drawsPictureBeside`), but a control needs what the slide
would draw after its choice. Each round's fix copied one more of core's
rules into Studio (whether to offer Beside, whether to offer a video), and
the next round found an edit the copy missed: a picture behind offered
Beside while another was held, and a video import finishing onto a block
that had become a held still while it was prepared. Most edits are
bindings, so there is no one edit function to guard.

## Decision

- **What isn't drawn is said from the slide as it is.** Every picture or
  chart a slide carries and doesn't draw shows, on its row, core's
  `undrawnMessage(for:)` on an arranged slide, and on a laid-out slide a
  picture's two sentences of Studio's own, since core has no reason for a
  layout. That covers a layout change, a delete, Duplicate, undo and an
  agent's deck without guarding any of them, so those edits stay free.
- **A choice is offered only where the slide it makes loses nothing
  drawn.** `lost(from:to:)` is the pictures and charts one slide draws that
  the edited slide still carries and doesn't, each with core's reason
  where there is one. Each choice on a picture's row (beside the text,
  behind the slide, a looping video, a clip) is offered only where it is
  empty; the current value always is, so no picker goes blank. Withheld,
  its reason is said.
- **Async completions ask the same before they write.** A video or clip
  import judges `attaching(_:to:)` on the slide as it is when it finishes,
  before its files are moved into the deck; where the slide would lose a
  picture, the video is dropped and the reason said. Studio's `placing`
  for a new movie takes a way only where it loses nothing but the picture
  it replaces.
- **One rule on laid-out slides too.** A picture behind isn't offered
  Beside while another stands beside the words, nor one beside offered
  Behind while another is behind: the other would no longer be shown,
  where before it was silently said to be "already" there.
- **Read in one place.** Only `SlideStudioPictureChoices` names
  `heldPicture`, `refusals` or `drawsPictureBeside` among Studio's files,
  held by a source test.

## What follows

- A held still offered no video or clip of its own, with `.moving`'s
  reason, until 0069's amendment of 2026-11-30 took `.moving` away: it is
  now offered both wherever the slide each makes loses nothing, judged as
  any choice is, and that reason's wording went with it.
  A framed picture moved behind the slide can come back beside the words;
  a picture behind isn't offered Beside while another is held.
- A choice that would only lose a picture already undrawn is offered: it
  loses nothing drawn.
- **Amended by 0094: a choice also keeps the slide's words where they
  stand.** Each words block the slide draws stays in its frame, and each
  caption credits the block it credited, one following its own picture
  excepted (`displaced`). A second picture behind the slide put beside the
  words had taken the first's credit as its caption.
- Studio's `placing` line is defensive: no way it tries was found that
  draws the new movie and loses another picture.

## Rejected

- **Guarding each edit:** most are bindings; Duplicate, undo and an agent's
  deck reach the slide without one.
- **A rule per control copied from core** (the rounds' fixes): each copy
  missed an edit the next round found.

# 0084. Studio offers a picture only the choices that keep what the slide draws

Status: Accepted, 2026-11-29. Built (`lamp-bible-macos`:
`SlideStudioPictureChoices`, its `lost(from:to:)`, `offers(for:on:)`,
`reason(for:on:)` and `attaching(_:to:)`, read by `SlideStudioView`'s picture
rows, its two video imports and its movie `placing`, held by
`SlideStudioPictureChoicesTests`). Extended 2026-11-30 by the composition
plan's item 8, step 4, to the Frame menu of the picture or chart beside the
words (`frameOffers(for:on:)`, read by `SlideStudioFrameMenu`; **What
follows**). Extends 0069: what a slide plays was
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
- **The Frame menu covers the picture or chart beside the words**
  (2026-11-30, the composition plan's item 8, step 4). On an arranged
  slide, the block its layout draws beside the words (`plan.image`), the
  one a frame can hold (0080, 0094), has a Frame menu: each frame the slide
  draws, then No Frame. A frame is offered only where the slide it makes
  draws the block there, loses nothing drawn and keeps every words block
  where it stands; No Frame, which leaves that block undrawn on any
  arranged slide, only where it loses nothing, so only where the block
  isn't drawn now. So a held picture or chart isn't taken out of its frame
  from the menu, which would hide it; Behind, or removing it, does what
  that would. A withheld choice is shown dimmed with its reason as the
  item's second line, the native menu item's subtitle, in core's words
  where core has a reason, as Add Chart's is (below). Each
  choice is one step of Studio's undo (`SlideStudioUndo.write`). Any other
  picture or chart has no Frame menu. Held by
  `everyOfferedFrameDrawsTheBlockAndLosesNothing`, which also finds nothing
  withheld that would keep all of that, and five named tests.
  After Codex's first round on it: a chart is offered a frame only where
  the frame gives it the room a layout gives one, inside its padding as
  drawn and on the deck's grid, core's `givesAChartItsRoom`, the question
  the validator's size warning asks (a frame a hundredth of the slide high
  had been offered, and the chart drawn in no height); a picture has no
  least room, scaling whole into what its caption leaves, so its frames
  are judged as before. Add Chart asks the same, so it never puts a chart
  in a frame the menu would withhold. After Codex's third round: where
  the chart's caption will stand under it in the frame, the frame must
  also leave the chart that room past one line of the caption, measured
  (0094's `LampHeldChartCaption`), else it is withheld saying so; and a
  frame value that isn't a name, such as a number, counts as stored, like
  a stale name, so No Frame clears it. Add Chart says a hidden or moved
  block before a frame too small, since a larger frame would still hide
  or move it. After Codex's fourth round: that holds only for a frame big
  enough for a chart; one too small by its size is said to be, even where
  it would also move words, and a frame whose only fault is its room is
  named before it (pinning words a too-small frame would move had left Add
  Chart withheld, where enlarging the empty frame beside it would not
  have). And the Frame menu works its choices out only as it opens: closed,
  its label is where the picture is drawn, and SwiftUI evaluates a menu's
  content only as it builds it (measured: on a slide of 252 frames an edit
  elsewhere on it re-rendered the closed menu in 0.17 seconds before, 0.002
  after, in Debug). And a block naming a frame the slide doesn't draw,
  or a blank name, shows no choice as made, so No Frame clears the name
  (it had shown as chosen, and choosing it again did nothing).
- **A withheld menu item says why in the item** (Codex's second round on
  item 8's step 4). The reasons on Add Content's Chart and Picture, Add
  Video's three items and the Frame menu had been each item's `.help`, a
  tooltip, and this record and 0094 said hover showed it and VoiceOver
  read it as the hint. That was wrong for menus: macOS shows no tooltip on
  a disabled menu item, so the reason was never seen. It is now the item's
  second `Text`, which SwiftUI gives AppKit as the item's subtitle, drawn
  under its title and wrapped; `.help` stays. Checked by building the
  native menu from Studio's own item views (`NSHostingMenu`) and reading
  each item's subtitle, enabled state and check mark back
  (`aWithheldMenuItemSaysWhyAsItsSubtitle`).
- **Left: a picture can be offered a frame too small to show it** (Codex's
  second round on item 8's step 4, declined). A held picture's caption is
  fitted first and the picture takes what is left, so in a frame a
  hundredth of the slide high it can have no room at all. A picture has no
  least room without measuring its caption's text, which Studio can't do;
  the result shows at once in the preview and is one undo away. A later
  fix could give a held picture a least inner height.
- Studio's `placing` line is defensive: no way it tries was found that
  draws the new movie and loses another picture.

## Rejected

- **Guarding each edit:** most are bindings; Duplicate, undo and an agent's
  deck reach the slide without one.
- **A rule per control copied from core** (the rounds' fixes): each copy
  missed an edit the next round found.

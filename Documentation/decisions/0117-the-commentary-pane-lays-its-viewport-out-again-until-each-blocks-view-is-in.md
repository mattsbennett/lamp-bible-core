# 0117. The commentary pane lays its viewport out again until each block's view is in

Status: Accepted, 2026-12-01. Mac bbc4d836 on main (on 817c5803).
Held by `CommentaryBlockAttachmentTests`:
`aFigureOnScreenWhenTheChapterOpensIsDrawn` and
`aFigureAJumpBringsOnScreenIsDrawn`. Follows the M2 body work that draws a
unit's figures, tables and pictures as attachments in the pane.

## Context

The owner opened the study pane's commentary on ESVSB at Revelation 21 in
the installed build (Mac c3925562). The pane drew the bar, the front-matter
entry line, the chapter title, the outline path, and the first unit's
heading and first paragraph. Below that it was blank until he scrolled a
little.

The first unit of that chapter holds a paragraph and then a figure: a
diagram with a title, two paragraphs, a picture and a caption, taller than
what is left of the pane. The pane draws a figure as a
`CommentaryBlockAttachment`, one U+FFFC paragraph whose view
(`CommentaryBlockViewProvider`) hosts the book reader's SwiftUI view.

TextKit 2 makes an attachment's view provider a run-loop turn after the
viewport pass that lays its paragraph out. It puts the view into the text
view only at a later viewport pass. Nothing in the pane ran one: the layout
ahead lays out with `enumerateTextLayoutFragments(.ensuresLayout)`, which is
not a viewport pass, and the window's own layout and display passes do not
lay the viewport out either. A scroll does. So a figure on screen when a
chapter opened stayed out, and so did one a jump brought on screen.
Everything under the figure was off screen, because the figure's paragraph
filled the rest of the pane.

Shown in a hosted pane in a window off screen, with frames that ask for no
viewport pass (`GatePane.layOut` asks for two, which hid it): after 40
frames the figure's provider and view existed, but the view was not in the
text view. A 1 pt scroll put it in. A jump to a figure 11 units down behaved
the same.

The hypothesis we started with was ruled out the same way. Plain text
showed at the right size in nine cases, each with the viewport's fragments
covering the visible rect:

- shown at full size;
- shown short and then grown;
- shown at zero size and then sized;
- shown out of a window and then added;
- an entry line appearing above the pane;
- the width animated;
- the height animated from zero;
- shown at zero width.

A change of size after the show did put a figure in, because it runs a
viewport pass. That is why the bug shows only when nothing moves after the
first show.

## Decision

After each viewport pass, `CommentaryTextView` checks whether a block
attachment in the viewport has no view in the text view. A provider may
not be made yet, or its view may not be put in. If one is missing, the text
view queues one more `layoutViewport()` on the main queue, a turn later.
It goes on until each block in the viewport has its view.

- It looks only at the viewport. It lays out nothing above or beyond it,
  and nothing of the whole document. The layout-ahead rules (forward from
  the top edge only, 4 ms slices) are unchanged.
- One pass is queued at a time. Passes queued this way count up and stop
  at 10 in a row. A pass from anywhere else (a scroll, a resize, a grown
  view) starts the count again, so a provider that never gives a view
  cannot keep the main thread busy.
- The pass is TextKit's ordinary viewport pass, the same one a scroll
  runs. It ends in `textViewportLayoutControllerDidLayout`, so the pin is
  held there as it is after any pass (`holdPin`). Landing, the scroll link
  and the pin logic are unchanged.

## Alternatives rejected

- **Laying out again when the clip view's size changes, or after the entry
  line appears.** That was the brief's first guess. The probes showed
  those cases already draw, and they would not cover a figure on screen
  when nothing moves.
- **Forcing layout of the whole document, or `ensureLayout` above the
  view, at show.** This is not a viewport pass, so it would not put the
  view in. It would also break the rule that idle layout runs forward
  only, since laying out above the view moved it.
- **Queuing a viewport pass from the provider's `init` or `loadView`.**
  The provider is also made for paragraphs the layout ahead lays out off
  screen. And a view loaded is not a view put in: TextKit loads the view
  lazily, whenever `view` is read. Checking the viewport after the pass
  tests the condition itself.
- **Scrolling the pane by a point after a show.** It is a hack that looks
  like a person's scroll, and it would release the pin and lead the scroll
  link.

## Measured

`CommentaryPaneMeasurementTests` (LAMP_SCALE=1, 5 runs) was run on the
owner's Mac under the build lock, with the load average under 4 and no
compiler running. Means, before and after, in ms:

| fixture, width | viewport | whole |
| --- | --- | --- |
| nic-2.2, 410 | 4.0 / 4.0 | 21.5 / 21.4 |
| esvsb-2.3, 410 | 4.4 / 4.5 | 16.0 / 16.2 |
| +figures, 410 | 4.3 / 4.3 | 74.4 / 74.0 |
| +figures+24x40, 410 | 4.3 / 4.5 | 219.5 / 223.5 |
| front-matter-78k, 410 | 3.5 / 3.4 | 20.5 / 20.5 |

The 760-wide rows are the same, except one stalled run (nic-2.2's fifth
after the change: show, viewport and whole all 2.5x slower). Its other
four runs match the before numbers. The check walks the attachment
attribute over the viewport's characters, once per pass.

## Review

Codex reviewed it once. Its one finding (P2) stands as a recorded edge:
`textViewportLayoutControllerDidLayout(_:)` is a subclass callback from
macOS 27, and the app's deployment target is macOS 15, so on an older macOS a
figure that needs a second viewport pass can stay blank until a scroll. The
Mac app's one user runs macOS 27; a trigger for older releases is a follow-up
if that changes.

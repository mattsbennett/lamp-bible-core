# 0141. Words set by WebKit are not trialled

Status: Accepted, 2026-12-03. The owner's decision, closing the slide design
layer plan's item 11 (`../SlideDesignLayerPlan.md`) as decided, its gate G4
not run. Nothing in the code changes for it; 0142 takes the item's place.

## Context

The design layer draws a slide's background as a page in WebKit and its
words natively, in frames read from the page (0115, 0120). Item 11 was a
gated trial of the owner's first choice: one slide type, the banded table,
with its words set by WebKit too, adopted only if G4 held, the snapshot
judge giving the native judge's verdict on every frame of a native-words
corpus.

What prompted the trial was a table whose cells read unevenly: each frame
fits its own words, so one long cell is set smaller than its row.

## Decision

**Item 11 is closed without the trial.** Words stay blocks, set by
LampPresentationUI on every device. The uneven row is answered natively:
frames that belong together share one step down their sizes (0142).

The costs that decided it, each counted against a small gain:

- **A words digest decided twice.** Every check reads `slide.blocks`. Words
  set in HTML would need their text read back out of the page, in core and
  again in `validate_deck.py`, or a second source of truth: the class of
  defect 0069, 0070 and 0084 removed.
- **Typing as a redraw.** An edit to a cell's words would redraw the page,
  asynchronously, so a burst of typing and its undo would wait on WebKit
  rather than on a view, with a latest-wins redraw (0134) between each.
- **What a set slide loses.** A slide whose words are pixels in a still
  loses what native words carry: the reveal, emphasis and its reveal, text
  in a PDF, and each frame's own ink and cover judged on the device
  (0071, 0111).
- **The gain is small.** WebKit would set a table's cells evenly, which is
  what the owner wanted of it, and 0142 does that with a key.

## Rejected

- **Running the trial to G4 first.** The trial's costs above stand whatever
  G4 says: a passing judge removes none of them.

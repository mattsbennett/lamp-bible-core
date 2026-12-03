# 0138. Studio redraws designs when asked, as one step

Status: Accepted, 2026-12-02. `lamp-bible-macos`:
`LampStudioDesigner.redrawAll`, `LampStudioDesign.applyingBatch` and
`designsInOldLook`, and Studio's Redraw Designs; held by
`StudioDesignerTests`. Ruled by Fable on the slide design layer plan's item
10 (`../SlideDesignLayerPlan.md`), its sixth commit.

## Context

A design's still is drawn in its slide's theme, ground and shape. Change
one in Studio and every kit design in the deck is drawn in the old look.
0130 says nothing redraws a design by itself, a change of theme included:
a still that changes under the room by itself is worse than one known to
be old.

## Decision

- **A theme, type, ground or shape edit redraws nothing.** 0130 stands.
  Studio says how many kit designs an edit left in the old look
  (`LampStudioDesign.designsInOldLook`), with Redraw Designs beside it.
- **Redraw Designs is a command**, always in the Deck menu. It draws every
  kit design in the deck as the deck holds it, one after another, showing
  how far it is, and writes once, when the last drawing lands or fails, as
  one step of undo of its own, made as it is written and joined to nothing
  before it. One undo puts every old still back.
- **At the write, a slide takes its drawing only if it still holds the
  design the batch began from, and its page, settings, theme and size are
  still those it was drawn for** (0133's check). A slide whose own
  setting's drawing is on its way is passed over: that edit wins for its
  slide. A design whose drawing comes back with the
  fingerprint it holds, its still there, is left alone and writes no
  still; where none changed, there is no step.
- **A theme or shape edit while it draws cancels it**: nothing it drew is
  written, even where the edit lands with the batch's last drawing, since
  any slide drawn in a look other than its own drops the whole batch. So
  do an undo, a redo and another deck.
- **What Studio says follows the deck**: a design that failed to draw is
  still said to be in the old look, and an undo or a redo puts back what
  was said of the deck it restores.

## Limits

- **An edit landing in the same update of the view as the batch** is one
  change to the deck with it, and one step: undoing it undoes both. Both
  must come between two updates of the window.

## Wrong first

The first form redrew every design such an edit changed, at once, the
selected slide's first, and joined the drawings to the edit's step of undo
as they landed. Three rounds of Codex's review (on the sixth commit) each
found the same machinery wanting: held drawings replacing newer ones,
results tied to the wrong step, redraws pending as a deck was left (round
1); a read of a page's controls cancelling a held redraw, a colour's burst
split by a landing drawing, late drawings each a step, a drawing credited
to a later edit (round 2); an edit landing in the same update as a drawing
losing its step, older waiting redraws starting first (round 3). Fable
ruled for the command, a batch written whole: asynchronous results joined
to an earlier edit's step was the mistake.

## Rejected

- **Redrawing on the edit, joined to its step**: as above.
- **Marking the designs stale and saying nothing**: the author would find
  the old look only by looking for it.

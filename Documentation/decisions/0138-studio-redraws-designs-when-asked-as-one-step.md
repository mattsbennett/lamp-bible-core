# 0138. Studio redraws designs when asked, as one step

Status: Accepted, 2026-12-02. `lamp-bible-macos`:
`LampStudioDesigner.redrawAll`, `LampStudioDesign.applyingBatch` and
`designsInOldLook`, and Studio's Redraw Designs; held by
`StudioDesignerTests`. Ruled by Fable on the slide design layer plan's item
10 (`../SlideDesignLayerPlan.md`), its sixth commit. Amended 2026-12-04:
Redraw Designs and the old-look count take in every design Studio can
draw here, a workspace page's on the Mac that holds it (0154).

## Context

A design's still is drawn in its slide's theme, ground and shape. Change
one in Studio and every kit design in the deck is drawn in the old look.
0130 says nothing redraws a design by itself, a change of theme included:
a still that changes under the room by itself is worse than one known to
be old.

## Decision

- **A theme, type, ground or shape edit redraws nothing.** 0130 stands.
  Studio says how many kit designs are drawn in a look other than their
  slide's now, with Redraw Designs beside it. A look is what the page is
  handed: the theme's tokens and the slide's size, so an edit the page
  never reads, such as a type token, is no new look. It reads that from the deck
  on screen and the look each still was seen drawn in
  (`LampStudioLooks`), by the still's name, which stands for its bytes
  (0136), and its drawing's fingerprint, since two looks can paint the
  same bytes: a still first seen in a deck opened or read in is taken to be
  drawn in its slide's look then, and one Studio draws, in the look it was
  drawn in. So an undo, a redo or a copied slide is said as the deck
  holds it.
- **Redraw Designs is a command**, always in the Deck menu. It draws every
  kit design in the deck as the deck holds it, one after another, showing
  how far it is, keeping each new still encoded in memory, and writes the
  stills into the library, and the designs into the deck, only when the
  last drawing lands or fails: a batch cancelled leaves no still for sync
  to carry. The deck's change is one step of undo of its own, made as it
  is written and joined to nothing before it. One undo puts every old
  still back.
- **At the write, a slide takes its drawing only if it still holds the
  design the batch began from, and its page, settings, theme and size are
  still those it was drawn for** (0133's check). A slide whose own
  setting's drawing is on its way is passed over: that edit wins for its
  slide. A design whose drawing comes back with the fingerprint it holds,
  its still there, is left alone and writes no still, and its still is
  then known to be in the look it was drawn in; where none changed, there
  is no step.
- **A theme or shape edit while it draws cancels it**: nothing it drew is
  written, even where the edit lands with the batch's last drawing, since
  any of its designs, a changed still or not, now in a look other than the
  one it was drawn in drops the whole batch. So do an undo, a redo and
  another deck, and a batch is never written into a deck but its own.

## Limits

- **A slide deleted, or redrawn by its own setting, while a batch draws**
  still has the batch's still written, unused, for the prune and for
  sync: the batch learns only as it writes into the deck that the slide
  no longer takes it.
- **A design replaced by a reload while a batch draws** can be said, in
  its settings and in the batch's count, to have failed, where the design
  replaced did.
- **A setting's drawing on its way over a design a reload has since
  replaced** still makes the batch pass that slide over, though the
  setting's drawing will itself be dropped: the slide keeps its old
  still.
- **A typeface named in two Unicode spellings** is one look to Studio and
  two to the fingerprint, so a drawing can land and then be said stale.
- **A batch cancelled as it writes its stills** leaves those already
  written, unused, for the prune and for sync: the writing takes
  milliseconds, after every drawing has landed.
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

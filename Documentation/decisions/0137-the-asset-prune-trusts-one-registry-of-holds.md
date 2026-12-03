# 0137. The asset prune trusts one registry of holds

Status: Accepted, 2026-12-02. `lamp-bible-core`:
`LampPresentationDeckStore.pruneUnreferencedAssets(keeping:removing:)`,
which lists the folder before it reads what to keep; held by
`LampPresentationAssetFilesTests`. `lamp-bible-macos`:
`LampPresentationAssetHolds`, held by its prune tests in
`PresentationDeckSyncTests` and `StudioDesignerTests`. Ruled by Fable on the
slide design layer plan's item 10 (`../SlideDesignLayerPlan.md`), its fifth
commit.

## Context

The Mac removes the pictures and design stills in `Presentations/Assets`
that no saved deck names, when a deck is deleted: from Studio, from a sync
pass applying the writing-deletion ledger, and from undoing a writing's
import. Studio writes files before a saved deck names them. A still is drawn
and written before it lands in the deck; a picture is copied in before the
edit naming it is autosaved; an undo or a redo restores a deck that names
files no saved deck does. Review found the prune racing each of these in
turn, and each was patched on its own.

## Decision

- **One registry.** What the app still needs that no saved deck names is
  held in `LampPresentationAssetHolds`, and the prune keeps what it holds,
  as it keeps what the decks name. Nothing else in the app adds to what it
  keeps. The other thing kept is on disk: the pictures an undoable writing
  import would show again, from that import's undo record.
- **Who holds:** Studio's undo history, for every deck an undo or a redo
  could bring back, and the deck on screen, saved or not
  (`LampDeckEditHistory`); a still being drawn, from before it is written
  until the deck on screen names it or the drawing is dropped; a picture or a
  video Studio is adding, from before it is written until the edit naming it
  is on screen.
- **Order, with no clock or counter.** A hold is recorded before its file
  is written. The prune lists the folder first, then reads the holds and
  the decks, and removes only what it listed. A file in the listing was
  made before it, and its hold, if any, before that, so the prune sees the
  hold; a file made after the listing isn't touched. A still's name may
  already exist, unused, when it is drawn again, so the prune checks the
  holds once more as it removes, under the lock a hold is taken under
  (`LampPresentationAssetHolds.removeUnheld`): a hold is taken before that
  check or after the removal, never between. A hold let go once a deck on
  screen names the file is replaced by that deck's own hold before it is,
  and the history publishes each change to what it holds whole, so an
  undo's deck is held on screen as it leaves the history, and the deck a
  landed drawing replaces on screen is held until the history records it.
- **A hold is a token** its owner lets go of, or that goes with its owner.
  One leaked only keeps a file until the app is next opened.

## Limits

- **Another Mac's prune is carried out here whatever this Mac holds.** Deck
  assets' deletions travel between devices, so a file one Mac prunes is
  removed on the next sync pass of every other, though this Mac's undo, its
  unsaved deck or a drawing in flight still needs it. A slide whose still
  went so draws its ground (0127), and Studio offers Draw Again, which draws
  the design as the deck holds it and writes its still back; a plain picture
  stays missing, as one always could. Not closed: closing it means changing
  which deletions sync carries, or what a sync pass may refuse, rules the
  sync model in `../../Verification/` holds.

- **A still handed from a hold to a saved deck mid-prune.** The final
  check under the lock rereads the holds, not the saved decks. A still
  whose name already existed, unused, when it was drawn again, whose deck
  is saved after the prune read the decks, and whose every hold is let go,
  as by closing the window, before the prune's last check, is removed. All
  three must fall within one prune, which runs only as a deck is deleted.
  Not closed: closing it means reading every deck again under the lock.

## Rejected

- **Each holder adding to the prune's `keeping` as it was found.** Three
  rounds of review found three holders, and a fourth was waiting: a set the
  prune builds from whoever it knows of is only as sound as that list.
- **A grace period for new files.** A clock's length is a guess, and a test
  of it a test of timing.

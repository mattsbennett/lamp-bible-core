# 0130. A stale design is said, never redrawn

Status: Accepted, 2026-12-02. `lamp-bible-macos` d7fae2c0: `render_deck`'s
stale note, `LampDesignTool.staleNotes`; held by `DesignToolTests`'
`renderDeckSaysWhereADesignIsStale`. The slide design layer plan's item 8
(`../SlideDesignLayerPlan.md`), its ninth commit.

## Context

A design's `with` fingerprints what drew its still: the page, the files it
read, the theme, the settings and the size (0114, 0115). Change any of them
and the still no longer is what the page draws. A fresh fingerprint needs a
drawing, since it hashes the files the page asked for.

## Decision

**Nothing redraws a design by itself: not opening, syncing or importing a
deck, a change of theme, presenting or export. A stale still is drawn as
stored and judged from its own pixels. `render_deck`, in a workspace,
draws each design's page again without writing, and notes a slide whose
fingerprint differs from its `with`, or whose page isn't there.**

- **Said where it can be checked.** The page is drawn in the slide's theme
  and size with the settings the design records, through the helper's one
  design renderer. A design with no page or no `with`, or one that can't be
  drawn, is left to the validators, which speak of its shape.
- **A page that isn't there** is said too: a deck from another Mac arrives
  with its still and frames and no page (0126), so it can't be drawn again
  here, and the note says the still can't be checked.
- **The remedy is the agent's**: `render_design` again, and paste its
  `use`.

## Wrong first

`render_deck` and `render_design` share the helper's one design renderer,
which refused a drawing asked while another was under way as busy: the
stale check could skip a stale slide in silence, or make a drawing the
agent asked for fail (Codex, round 2 on item 8). Drawings now wait their
turn, in order.

## Rejected

- **Redrawing a stale design** on open, sync or a theme change: a page
  drawn here reads this Mac's files (0114), and a still that changes under
  the room by itself is worse than one known to be old.
- **Fingerprinting the output's bytes**: a drawing is needed either way, and
  the plan's G3 fingerprints the inputs.

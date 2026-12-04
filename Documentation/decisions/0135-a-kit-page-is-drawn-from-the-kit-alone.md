# 0135. A kit page is drawn from the kit alone

Status: Accepted, 2026-12-02. `lamp-bible-macos`: `LampDesignRenderer.isKitPage`,
`kitPagePrefix` and `render(page:in:size:theme:settings:)` for a kit page,
`LampDesignTool.staleNotes` and `render_design`'s `PageFolder`; the kit's
nine `templates/<name>.html`; held by `DesignKitTests`'
`aKitPageIsDrawnFromTheKitAlone` and `theStaleCheckChecksAKitDesign`, and
`DesignToolTests`' `aKitDesignIsDrawnAndCheckedWithOrWithoutAWorkspace`. The slide design layer plan's item 10
(`../SlideDesignLayerPlan.md`), its third commit. Amended what was then
0126 (a design's page stays in its workspace), since replaced by 0154;
answers 0114 (a page Lamp draws is walled in)
for the kit's own pages.

## Context

A design's page stays in its writing's workspace (0154), so a deck that came
from elsewhere, or a standalone deck with no workspace, can't be drawn
again. Studio (item 10) has to draw designs on any Mac: its gallery inserts
a template, and a theme edit redraws a deck's designs. Most of those are
Lamp's own templates, which item 7 shipped as scripts a page loads from the
kit. Drawn from a workspace, a template would read that workspace's
`Assets`, the wall of 0114 around a page whose author Lamp can't know.

## Decision

**The kit ships nine pages, `templates/<name>.html`, each loading the kit's
stylesheet and script and its own template. A design naming
`lamp/kit/templates/<name>.html` is drawn from the kit alone, on any Mac,
with or without a workspace.**

- **Named exactly.** One name ending `.html`, no further step, not hidden
  (`isKitPage`); anything else is a workspace page, drawn as before.
- **Listed in the kit's manifest**, checked before anything is loaded: a
  name the manifest doesn't list is no page (`notAPage`). The kit's files
  are served only as the manifest lists and hashes them.
- **Nothing of the Mac drawing it.** No workspace is opened, and the folder
  served as `Assets` is `/var/empty`. A setting naming a file, as the word
  study's picture does, reaches nothing, even one that climbs out of the
  kit to where a workspace's `Assets` would be served.
- **The same drawing on every Mac with the same kit.** Its fingerprint
  follows the template, the kit's bytes, the theme, the settings and the
  size, so `render_deck`'s stale check checks a kit design in any
  workspace, or with none, and says so where the deck names a template
  this Lamp's kit doesn't have.
- **`render_design` draws a kit page too**, and writes its still into the
  workspace's `Assets` as `<template>-<16 hex>.jpg`, where a design's still
  is kept, so a stale kit design is redrawn as 0130 says a stale design
  is.

So 0114 is answered for kit pages: their author is Lamp, their files Lamp's,
and they read nothing of the Mac that draws them. A design whose page is a
kit page is drawn again on any Mac, a synced or imported deck's included; a
workspace page stays in its workspace, drawn only as 0154 says.

## What it doesn't hold

- **Another Lamp's kit draws another still.** A kit page's fingerprint
  follows the kit's bytes, so a deck drawn by an older or newer Lamp reads
  as stale here, and redrawing it gives this kit's still. That is the
  stale check working, not a page from elsewhere.

## Wrong first

The first test took any error for a page the manifest doesn't list, so a
missing manifest check went unseen: an unlisted file can't be served
either, and the drawing failed in loading instead of being refused. It now
asks for `notAPage`. Nor did it show that `Assets` is empty for a kit page:
the shipped templates load only the kit, so serving a workspace's `Assets`
changed nothing it drew. The word study's picture, climbing to where
`Assets` would be served, now shows it. Codex then found the stale check
skipped where `render_deck` had no workspace, though a kit design needs
none; a stale kit design told to run `render_design`, which refused any
page outside `Assets`; and a template this Lamp lacks said nothing, where
a missing workspace page is said. Each is fixed above. Its second round
found that a workspace with no `Assets` yet refused a kit page, the still's
folder opened before anything else, so one is made for it now; that the
stale note told a call with no workspace to run `render_design`, which
needs one, so it says to run it from a writing's workspace; and that a
listed kit page whose bytes differ from the manifest was said to be
missing, so it is said to be damaged, as any kit file is. Its third round
found that a workspace page in `Assets` under `lamp/` took the kit's
address, served first, and drew the kit's template as its own, so such a
page is no page; and that the stale check said nothing of a damaged
template, and drew a missing one again for every slide naming it, so both
are said once and of every such slide.

## Rejected

- **Copying a template into the workspace's `Assets`** and drawing it as a
  workspace page: it would read that workspace's files, and a deck with no
  workspace couldn't be drawn.
- **Serving the kit's `templates` folder as `Assets`**: a second way into
  the kit beside its manifest, for nothing the templates need.

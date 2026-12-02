# 0126. A design's page stays in its workspace

Status: Accepted, 2026-12-01. Core: `LampPresentationSlideDesign.page`,
recorded and never read, and `LampPresentationSlide.assetPaths`, which
leaves it out (0125); held by `LampPresentationSlideAssetPathsTests`. The
slide design layer plan's item 8 (`../SlideDesignLayerPlan.md`), with its
second and third core commits. It answers the question 0114 left open.
Amended 2026-12-02 by 0135: a kit page, `lamp/kit/templates/<name>.html`,
is drawn from the kit alone on any Mac.

## Context

0114 asked what happens when a deck this Mac didn't build is drawn again:
the page reads this Mac's `Assets`, pictures its author never saw included,
and the still it bakes then syncs. Item 8 had to say where a design's page
lives once a slide names it. Its earlier plan put pages beside stills in
`Presentations/Assets`, a class of asset of their own. Three things stop
that:

- A page isn't its only source. What a drawing read (`Drawn.served`) the
  key names none of, so the Mac's prune would delete it.
- Only the still's name is fingerprinted. `with` hashes the page's path,
  so a page renamed to keep names apart changes its fingerprint and breaks
  its relative loads.
- The library's `Assets` is every deck's, so a page drawn there could bake
  any deck's pictures into a still that syncs.

## Decision

**A design's page stays in the writing's workspace, whose `Assets` doesn't
sync. The slide records its path (`design.page`); nothing imports, fetches,
prunes or checks it.**

- **A synced or imported deck arrives with its still and frames and no
  page**, so it is drawn as stored and can't be drawn again on that Mac.
  That answers 0114: a deck from elsewhere is never drawn again
  implicitly, so this Mac's pictures can't be baked into its still.
- **`page` is read only as a safe asset path**, as a still is; one that
  isn't reads as absent and is remembered as unreadable.
- **A kit page is the exception** (0135): `lamp/kit/templates/<name>.html`
  is drawn from the kit alone, with nothing of the Mac drawing it, so it is
  drawn again on any Mac. Drawing another Mac's workspace page again would
  need its sources in a folder of the design's own, served alone, synced as
  a class, on an explicit action; item 10 doesn't.

## Rejected

- **Pages and their files in `Presentations/Assets`**: the three reasons
  above.
- **The page's files listed in the key** to be synced: `served` is what one
  drawing read, not what the next will, and a list the agent writes would
  drift from the page.

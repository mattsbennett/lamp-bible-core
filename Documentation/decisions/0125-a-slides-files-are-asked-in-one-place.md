# 0125. A slide's files are asked in one place

Status: Accepted, 2026-12-01. Core: `LampPresentationSlide.assetPaths`,
asked by `LampPresentationDeck.referencedAssetNames` (and so the prune and
`LampPresentationLargeAssets.wanted`), `LampPresentationDeckStore.importAssets`
and the writing import's deck plan; held by
`LampPresentationSlideAssetPathsTests`. The slide design layer plan's item 8
(`../SlideDesignLayerPlan.md`), its third core commit. In core only: the
Mac's three listings (`LampWorkspaceFiles.paths(in:)`, `SlideThumbnail`'s
file states and `WritingImportRequestSupport`) still list blocks' files
until its core bump, the item's sixth commit, which amends this status.

## Context

A slide's design (item 8) names a file no block names: its still. Every
place that listed a deck's files listed its blocks' (`LampPresentationBlock.assetPaths`),
so the prune would delete a still only a design names, an import wouldn't
copy it, and a phone fetching by `wanted` would never ask for it. A core
that draws the still without naming it would have its stills pruned under
it, so naming comes first, in a commit of its own.

## Decision

**`LampPresentationSlide.assetPaths` is every file a slide names: its
blocks' files, then its design's still where the design is drawn
(`LampPresentationSlideDesign.drawnStill`). Everything in core that lists a
deck's files asks it.**

- **The still is not large.** `largeNames` stays the blocks' videos and
  clips, so a phone with large files off still holds a design's still, as
  it holds every picture.
- **A design's page is not among them**: it stays in the writing's
  workspace (0126).
- **The writing import** renames a design's still as it renames a block's
  picture, by the deck's id and the file's bytes, so the copy it stores is
  the one the slide names.
- **Shipped phones pay for it.** A phone on 1.2.1 fetches every file in
  `Presentations/Assets` it doesn't hold, then prunes what its own blocks
  don't name. A still named only by a design is downloaded and deleted on
  every sync pass, as videos already are. Accepted: it costs bandwidth, not
  correctness, since a shipped phone ignores the design and draws the slide
  without it, and it ends when the phone updates. New phones fetch by
  `wanted`, which names the still with this commit alone.
- **No merge decision moves.** A still is an asset like any other, kept
  while a deck names it; the sync model in `Verification/` and the
  boundaries in `coverage.json` are unchanged, and
  `SyncVerificationCoverageTests` passes as it did.

## Rejected

- **A design's still as a background block only**, so the existing
  listings found it: a shipped phone would draw it under a layout's words,
  over cards drawn for frames it doesn't know. The plan's fallback for old
  phones writes such a block only where the design drew no frames.
- **Each listing extended where it stands**: the next file a slide names
  would be missed in one of them again.

# 0119. The kit ships beside three.js and is served by its manifest

Status: Accepted, 2026-12-01. `lamp-bible-macos` 8725dfd1:
`Resources/AnimationRuntime/kit/`, `scripts/kit_manifest.py`,
`LampDesignRenderer`'s `DesignManifestFiles` and `DesignFiles`, held by
`DesignKitTests`. Item 7 of the slide design layer plan
(`../SlideDesignLayerPlan.md`), its first commit; it extends the wall of
0114 and the fingerprint of 0115.

## Context

A design page (0115) is to be made from Lamp's kit: a stylesheet, a script
and a script per template, which draw what lies behind a slide's words from
the theme's tokens. The kit is Lamp's, not the agent's: a template that
changes must change every design drawn from it, and the same kit must draw
the same picture on every Mac. So the page has to load it from Lamp, at an
address it can't write to, and a design's fingerprint has to say which kit
drew it.

Lamp already serves one set of its own files to a page that way: three.js,
from `AnimationRuntime/three` and its `MANIFEST.json` (0027), each file read
once a session, hashed, and refused if it differs from the manifest (0114).

## Decision

**The kit lives in `AnimationRuntime/kit/`, beside `three/`, with a
`MANIFEST.json` of the same shape, and a design's page is served it at
`/lamp/kit/` by that manifest.**

- **Shipped whole.** The package copies `Resources/AnimationRuntime` whole,
  and so do the app's and the helper's Xcode copy phases, as a folder
  reference. A session finds the kit as the folder beside three's.
- **Listed by a script.** `scripts/kit_manifest.py` writes each file's
  SHA-256 into the manifest, under the package name `lamp-kit` and version
  `1`. It refuses a hidden file, a link, or anything but plain files and
  folders, since the folder ships whole. A test holds the folder and the
  manifest equal: every file listed with its hash, and nothing unlisted.
- **One manifest-checked file set, used twice.** three.js and the kit are
  each a `DesignManifestFiles`: a path the manifest doesn't name is refused
  before anything is kept, and a file is read once a session, its bytes
  hashed, and refused if they differ from the manifest. A drawing answers
  `/lamp/three/…` and `/lamp/kit/…` from these before it looks in `Assets`,
  so a folder in `Assets` named `lamp` is never served at those paths.
- **Fingerprinted by its bytes.** Each kit file served enters the drawing's
  `served` list under its path and its bytes' hash, as every other file
  does, so `fingerprint(…)` covers it with no change of form, and the
  reader's version stays 4. A page that loads no kit file keeps its
  fingerprint whatever the kit holds.
- **Design pages only.** An animation's page (`SceneFiles`) isn't served the
  kit.
- **What it holds now.** `kit.css` with `.lamp-slide` and the derived
  colours. `.lamp-slide` is the whole slide: absolutely placed over it,
  square, clipping, with the golden deck's margins as padding. It is the
  wrapper 0115's clip rule exempts, since what it cuts is off the slide.
  The derived colours are the tokens mixed, in sRGB:
  - `--lamp-surface`, the ink at 6% over the ground;
  - `--lamp-quiet`, the ink at 65% over the ground;
  - `--lamp-hairline`, the accent at 22% opacity;
  - `--lamp-shade`, the ground 70% of the way to black under light ink or to
    white under dark ink, chosen by the ink's OKLCH lightness.

  A test draws each over the ground in Vespers and Parchment and finds it
  within 3/255 of the same mix made in Swift. WebKit draws the shade's
  relative colour as written; the test fails with the direction reversed.

## Rejected

- **The kit in the deck skill**, copied into each workspace as three.js once
  was (0027's context). The agent could change it, two workspaces could
  differ, and a design would not say which kit drew it.
- **The kit's version in the fingerprint** in place of each file's hash. A
  file edited without the version raised would draw differently under the
  same fingerprint; the hash can't be forgotten.
- **Serving the kit to animations.** Nothing there uses it yet, and the
  animation renderer's wall is its own (0114).
- **`transparent` in a mix** for the hairline. It is a colour name, and the
  plan has the kit name none (its commit 3 lints for them); the accent's
  relative colour at an alpha says the same from the token.

# 0122. The lit ground and tone are canvas, with the kit's own grain

Status: Accepted, 2026-12-01. `lamp-bible-macos` 3049db5e: `kit.js`'s
`lampKit.color`, `ground`, `tone` and `frame`, held by `DesignKitTests`'
`theLitGroundDrawsAlikeEachTime`, `theLitGroundIsLitFromTheTokens`,
`mathRandomBeforehandChangesNoPixel`,
`aColouredPictureTonedInAGreyThemeComesOutGrey` and
`aKitFrameLiesOnItsCanvasCard`, and `DesignTemplateTests`'
`aPictureIsGhostedOverTheLitGround`. Item 7 of the slide design layer plan
(`../SlideDesignLayerPlan.md`), its fourth commit.

## Context

The golden deck's grounds were the agents' canvas drawings: a glow of the
accent from a light above the slide, a vignette, grain, and pictures toned
to the palette ("ghosts"). The owner loves them ("I also love the custom
drawn backgrounds"). They hard-coded their colours, and their grain came
from a generator seeded in the page.

CSS can draw gradients but not grain added to the same pixels, so a CSS glow
bands on a projector; and it can't map a picture's luminance onto two
theme colours.

## Decision

**`kit.js`, a classic script, sets `window.lampKit`, which draws the lit
ground and tones pictures on a canvas at the slide's own pixels, from the
theme's tokens, with grain from its own seeded sequence.**

- **`color(name, alpha)`** gives a token's colour, `ground`, `ink`,
  `accent`, the derived colours of 0119 or `highlight-<name>`, as a canvas
  reads it: the browser resolves the token as a relative colour, so the
  script names no colour (0121).
- **`ground(options)`** draws the ground token, lit by a glow of the accent
  from a light at (0.12, −0.15) of the slide, 20% at its centre, 6% at 0.45
  of its reach (0.95 of the slide's width) and none past it; then a
  vignette in `--lamp-shade` from 0.35 of the height out to 0.75 of the
  width, at 0.45; then grain, ±3.5/255. Each is an option (`glow`, `light`,
  `vignette`, `grain`, `seed`). The three are summed in each pixel before
  it is stored, so the grain dithers the gradients rather than lying on
  banded ones. A test computes the grainless ground in Swift from the theme
  and finds each pixel within 2/255.
- **Shade moves away from the ink, by rule**: it is 0119's `--lamp-shade`,
  the ground toward black under light ink and toward white under dark ink.
  So a vignette darkens a dark theme's edges and lightens a light theme's,
  in both cases away from the words' ink. No theme has a shade of its own.
- **The grain is the kit's own sequence**, seeded, never `Math.random`. Lamp
  pins `Math.random` for each drawing (item 6's renderer), but a page that asks it for
  numbers first would move a grain drawn from it. A test asks it a thousand
  times and finds no pixel moved past 1/255, and finds that the same ground
  without grain differs, so there is grain to move.
- **`tone(picture, options)`** maps each pixel's luminance onto the ground
  to the ink (or to the accent), or washes the picture toward the ground.
  Given a canvas as `into`, such as the one `ground` returns, it draws the
  toned picture onto that canvas as it is, never resized, at an alpha and
  by the picture's own alpha, over what the canvas already holds, then an
  optional radial fade to the ground: the golden deck's ghost over the lit
  ground. Given `into: true`, it draws on a new canvas over the slide. A
  coloured picture toned in a grey theme comes out grey, and where the
  picture is clear the lit ground is as it is with no picture, to the
  pixel.
- **`frame(name, rect, options)`** places a frame of Lamp's words at a rect
  given as fractions of the slide, its border box that rect and its padding
  in design units, with its align, anchor, size, scale, ink, rule and takes.
  So a canvas page states its geometry once, draws its card there, and puts
  the frame on it: a test finds the frame's surface on the drawn card's
  edge, to a pixel, in two themes and both shapes.
- **Drawn alike every time**: five draws in each shape, fresh and kept,
  agree to 1/255 in every cell.

## Wrong first

Codex's first round on the item found `tone` resizing the canvas it was
given, which clears a canvas whatever its size: the word study's picture
wiped the lit ground under it, its glow, vignette and grain, even at an
alpha of 0. A canvas given is now drawn on as it is, and
`aPictureIsGhostedOverTheLitGround` holds the ground's pixels where the
picture is clear.

## Rejected

- **CSS gradients for the glow and vignette**: they can't be dithered by
  grain in the same pixels, and band.
- **WebGL or three.js for the ground**: a 2D canvas is enough, and keeps a
  design page drawing with no GPU state between drawings.
- **Grain from `Math.random`**: Lamp's seed makes it repeatable for one
  page, but not for a page that asks it for numbers before the kit does.
- **A shade per theme**, such as the golden deck's #0A0406 for Vespers. A
  theme-by-theme constant is exactly what the kit is to have none of.

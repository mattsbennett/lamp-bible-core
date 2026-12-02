# 0122. The lit ground and tone are canvas, with the kit's own grain

Status: Accepted, 2026-12-01. `lamp-bible-macos` 3049db5e: `kit.js`'s
`lampKit.color`, `ground`, `tone` and `frame`, held by `DesignKitTests`'
`theLitGroundDrawsAlikeEachTime`, `theLitGroundIsLitFromTheTokens`,
`mathRandomBeforehandChangesNoPixel`,
`aColouredPictureTonedInAGreyThemeComesOutGrey` and
`aKitFrameLiesOnItsCanvasCard`, and `DesignTemplateTests`'
`aPictureIsGhostedOverTheLitGround`. Item 7 of the slide design layer plan
(`../SlideDesignLayerPlan.md`), its fourth commit. Amended 2026-12-01,
`lamp-bible-macos` 574961d4 and record 0128: the grain moves a pixel only
away from the ink (**Decision**, "Grain only away from the ink"), held by
`theLitGroundIsLitFromTheTokens`; and 2026-12-02, Codex's third round on
the Mac's item 8: which way is away is read from the ink's luminance and
each pixel's, held by `grainMovesAwayFromTheInkByLuminance`.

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
  width, at 0.45; then grain, up to 7/255 away from the ink. Each is an option (`glow`, `light`,
  `vignette`, `grain`, `seed`). The three are summed in each pixel before
  it is stored, so the grain dithers the gradients rather than lying on
  banded ones. A test computes the grainless ground in Swift from the theme
  and finds each pixel within 2/255.
- **Shade moves away from the ink, by rule**: it is 0119's `--lamp-shade`,
  the ground toward black under light ink and toward white under dark ink.
  So a vignette darkens a dark theme's edges and lightens a light theme's,
  in both cases away from the words' ink. No theme has a shade of its own.
- **Grain only away from the ink** (amended 2026-12-01, record 0128, and
  2026-12-02). The grain moves each pixel by 0 to 7/255 away from the ink
  token: lighter where the pixel without grain is at least as light as the
  ink by luminance, darker where it is darker. It was ±3.5/255, and then
  shade's direction, which the shade token chooses by the ink's lightness
  alone: on white, mid grey ink (`#747474`) counted as light, and the grain
  darkened the white toward it, to `#F8F8F8` at 4.40:1. So no grained pixel
  is nearer the ink than the ground without grain, and a design's still, read unsoftened
  with each cell's extremes (0128), can't read worse at grain 1 than at 0,
  in any theme, by construction. Read so, two-sided grain had made the
  steps template's accent numbers in Linen need a cover of 0.21 and 0.18;
  one-sided, they read 4.58 and 4.62 with none. It protects the ink
  token only: another colour on the far side of a pixel from the ink,
  such as an accent darker than a dark theme's ground, has the grain
  moving toward it. How the one-sided grain looks in a room is for the projector test.
- **The grain is the kit's own sequence**, seeded, never `Math.random`. Lamp
  pins `Math.random` for each drawing (item 6's renderer), but a page that asks it for
  numbers first would move a grain drawn from it. A test asks it a thousand
  times and finds no pixel moved past 1/255, and finds that the same ground
  without grain differs, so there is grain to move.
- **`tone(picture, options)`** maps each pixel's luminance onto the ground
  to the ink (or to the accent), or washes the picture toward the ground.
  The picture is composed on a layer of its own: toned, then, given a
  `mask`, faded out around a place, the fade taking the picture's own
  alpha away so what lies under it shows through. That layer is then drawn
  once onto the destination, at an alpha. Given a canvas as `into`, such
  as the one `ground` returns, the destination is that canvas as it is,
  never resized, so the result is the golden deck's ghost over the lit
  ground; given `into: true`, a new canvas over the kit's canvases already
  on the slide, such as the lit ground's, and under the page's structure.
  So wherever the picture is clear or faded out, inside the fade too, and
  at an alpha of 0 everywhere, the destination keeps what it had, to the
  pixel. Without `into`, the toned layer itself is returned, taking the
  alpha too. The picture may be an address, an image element, which `tone`
  waits on until it is decoded (making a lazy one eager first), or a canvas
  or other source ready to draw.
  A coloured picture toned by duotone in a grey theme comes out
  grey; `wash` keeps the picture's own colour, mixed toward the ground, by
  design.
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

Its second round found two more in `tone`. The fade was painted in the
ground's colour onto the destination after the picture was drawn, so
inside the fade the lit ground lost its glow and grain even where the
picture was clear, and even at an alpha of 0; the fade is now the
picture's own, on its layer, and the test reads the clear part inside the
fade too. And a picture drawn `into: true` was put first in the slide,
under a lit ground drawn before it, which hid it; it now goes just over the
kit's canvases (`aPictureOnACanvasOfItsOwnLiesOverTheGround`).

Its third round found two more in `tone`: an image element whose `src`
had just been set was drawn before it had a size, so the page got a blank
canvas (`anImageJustGivenItsSourceIsTonedOnceDecoded`); and the layer
returned without `into` ignored its alpha (`aLayerToneReturnsTakesItsAlpha`).
Waiting on the decode then hung on a lazy image taken out of the document,
which never starts loading; `tone` makes an incomplete lazy image eager
before it waits (`aLazyImageOutOfTheDocumentIsToned`).

`tone` was found short in the first two rounds, a new way each time, in the
same class: what it drew onto that wasn't the picture's. Both fixes were judged
mechanical, a layer and an order the record already meant, so they weren't
sent back to the planner.

## Rejected

- **CSS gradients for the glow and vignette**: they can't be dithered by
  grain in the same pixels, and band.
- **WebGL or three.js for the ground**: a 2D canvas is enough, and keeps a
  design page drawing with no GPU state between drawings.
- **Grain from `Math.random`**: Lamp's seed makes it repeatable for one
  page, but not for a page that asks it for numbers before the kit does.
- **A shade per theme**, such as the golden deck's #0A0406 for Vespers. A
  theme-by-theme constant is exactly what the kit is to have none of.

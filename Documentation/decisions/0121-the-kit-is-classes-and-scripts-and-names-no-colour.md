# 0121. The kit is classes and scripts, and names no colour

Status: Accepted, 2026-12-01. `lamp-bible-macos` d81f94b4: `kit.css`'s structure
classes, held by `DesignKitTests`' `theKitNamesNoColour`,
`aGreyThemeDrawsGrey` and `cardAndBandEdgesAreWhereTheirSurfacesAreRead`.
Item 7 of the slide design layer plan (`../SlideDesignLayerPlan.md`), its
third commit; the kit is served as 0119 says. This commit lands the
classes; the script (`kit.js`) and the template scripts follow in the
item's fourth and fifth commits, under the same lint.

## Context

The golden deck's pages drew from the agents' `vespers.js`, which hard-codes
about 30 colours. The owner wants the design colours "dynamic": the same
design in any theme. A colour named anywhere in the kit is one a theme
change can't reach, and one that can make a theme's words unreadable over
what the kit drew.

The kit also has to leave Lamp's reader able to see every frame. A custom
element's shadow root would hide the frames inside it from the reader,
which looks only at the page's own document.

## Decision

**The kit is CSS classes, one classic script and one script per template:
no custom elements, no shadow roots. It names no colour of its own.**

- **The classes** (in `kit.css`, beside `.lamp-slide` and the derived
  colours of 0119):
  - `.lamp-card`, a flat surface with a hairline edge, square to its border
    box; `.lamp-ruled` adds an accent bar inside its top, `.lamp-raised` a
    shadow in shade below it;
  - `.lamp-band`, the accent at 16% over the surface, hairlines above and
    below;
  - `.lamp-grid`, `.lamp-table` and `.lamp-steps`, equal columns by
    `--lamp-columns`; a table's `.lamp-head` cells stand on a band over an
    accent rule, its `.lamp-alt` cells on the surface;
  - `.lamp-timeline`, a line across with `.lamp-dot`s on it;
  - `.lamp-rule`, an accent bar across or, `.lamp-down`, down;
  - `.lamp-quote-mark`, an opening quotation mark in the heading face.

  Sizes are in design units. Nothing clips, so a frame inside any of these
  is read at the size it is drawn (0115's clip rule).
- **A card is flat, and unshadowed unless raised**, so its words are judged
  over one colour and its border box is where its surface is read. A test
  draws a card and a band in Vespers and Parchment and reads three pixels
  in from the middle of each edge (the surface) and three out (the ground).
- **Colours only from tokens.** Every colour is a token, a `color-mix` of
  tokens, or a relative colour from one (`oklch(from var(--lamp-…) …)`). A
  lint reads every kit file, comments left out, and refuses a `#hex`; a
  colour function that isn't a relative colour from a Lamp token; a six-digit
  `0x` number; and any of CSS's named colours or `transparent`, as a word in
  a stylesheet or inside a string in a script. The lint is checked against
  samples it must catch and samples it must pass.
- **A grey theme draws grey.** The classes drawn in two grey themes, one
  dark and one light, leave no cell's red, green and blue more than 3/255
  apart. This catches what the lint can't: a relative colour from a token
  with a hue of its own, which the lint passes.

## Rejected

- **Custom elements** (`<lamp-card>`): a shadow root hides frames from
  Lamp's reader, and Lamp would have to read through it, a second way to
  find a frame for the wall of 0114 to hold.
- **A palette of the kit's own**, such as the golden deck's colours as
  defaults: any colour the kit names is one a theme can't change.
- **A card with the golden deck's drop shadow by default.** Three pixels
  outside its edge would then be shadow, not ground, so the edge test
  couldn't say where its surface is; the shadow is `.lamp-raised`'s.
- **A lint without the grey test.** A relative colour can carry its own
  lightness, chroma and hue while naming a token, and only drawing shows it.

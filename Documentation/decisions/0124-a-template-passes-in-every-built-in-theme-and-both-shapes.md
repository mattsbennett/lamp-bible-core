# 0124. A template passes in every built-in theme and both shapes

Status: Accepted, 2026-12-01. `lamp-bible-macos` 9b429d44: the kit's
`templates/*.js` and `lampKit.template`, held by `DesignTemplateTests`'
`eachTemplateInEachTheme`, `theMarkedSurfacesAreWhereTheyAreDrawn`,
`theTemplatesKeepTheGoldenGrid`, `aTemplateOffersItsSettingsAndKeepsThemInRange`
and `aTrueOrFalseForANumberTakesItsDefault`. Item 7 of the slide design
layer plan (`../SlideDesignLayerPlan.md`), its fifth commit, and Codex's
first round on it. Amended 2026-12-01 by 0128: a design's still is drawn
and judged unsoftened, which this matrix wasn't (**Judged on the softened
path**).

## Context

The owner wants ordinary users to reach the golden deck's design and type.
Its 62 canvas pages fell into nine kinds of slide: a section, a statement, a
number, a word study, a quotation, cards, a table, steps and a timeline.
The kit (0119, 0121, 0122) can draw each, but a template is only worth
offering if any deck can use it: in whatever theme the deck takes, at
either shape, with the counts a user can set, and with Lamp's own judge
finding its words readable without laying a cover over the design.

## Decision

**Each of the nine templates is one script, `templates/<name>.js`, that
an agent loads after `kit.css` and `kit.js` in a six-line page. Each passes
in all seven built-in themes, both shapes, at its defaults, and in Vespers
at each count's least and most and each toggle turned the other way.**

- **A template is its schema, markup and geometry.** `lampKit.template`
  writes its schema into the page for Lamp to read, reads the settings Lamp
  gave against it (a count a whole number in its range, an amount in its
  range, a choice one offered, anything else its default), draws the lit
  or flat ground, and lays out the template's structure and frames, each
  frame placed at a rect as `lampKit.frame` places one. One file a
  template, so a change to one stales only its own designs' fingerprints.
- **Every template also offers** `ground` (lit or flat), `glow` and `grain`.
- **The templates and their frames**, named as the golden deck named them:
  - `section`: `t` (56 at a scale of 2.5) and `s`; `align`, center or
    leading.
  - `statement`: `t` (40 at a scale of 2, beside a leading rule of 8 that
    Lamp draws); `rule`.
  - `number`: `n` (96, in the accent), `s` and `q` (beside a rule of 4);
    `marks`, 0 to 60. Its light is over the marks, away from the number.
  - `word-study`: `w` (64 at a scale of 2.5), `t`, `g`, and `p` while
    `passage` is on; `picture`, toned into the ground.
  - `quote`: `q` (52); `mark`, the kit's quotation mark.
  - `cards`: `head`, and `h0…` and `c0…` on a card each; `columns` 2 to 4,
    `rule`.
  - `table`: `head`, `h0…` on the head band and `r0c0…`, each cell a frame;
    `columns` 2 to 4, `rows` 2 to 5, `band`.
  - `steps`: `head`, `n0…` (72 in the accent across, 60 down) and `i0…`;
    `steps` 2 to 5, `across`.
  - `timeline`: `head`, `y0…` and `l0…`; `events` 3 to 8, `zigzag`.
- **The golden grids.** Steps lie at x 0.07, 0.375 and 0.68, 0.25 wide;
  cards at 0.073, 0.373 and 0.673, 0.254 wide, their heads at y 0.256 and
  bodies at 0.375. Other counts keep each grid's margins and gap. A test
  holds both to 0.005.
- **What the test draws.** Each template is drawn from the six-line page,
  with the golden deck's faces and type laid over the theme (sans words,
  serif headings, small-caps citations tracked 0.05), its frames filled
  with words of the lengths the golden deck gave them, and the slide drawn
  by the wash solve's probe at no wash. For each drawing: the frames are the
  test's own list for those settings; every frame is judged and its words
  lie within its own box to half a design unit; nothing overflows; and the
  probe passes with nothing covered. 166 drawings in all.
- **Words on what the template drew (G2).** A template marks what it draws
  for words to stand on with `data-lamp-surface`: each card, each table
  cell, each step's column (across), and each timeline event's dot. In each
  of the 166 drawings the test reads those marks from the page the still
  was taken of, finds the marks it expects for the settings, and holds
  each frame's words inside what it stands on, to half a unit: a card's
  head and body inside the card, a cell's words inside the cell, a step's
  words inside its column; and a timeline's date and words centred on
  their dot, to two units. So the matrix holds words against the marks;
  that a mark is where its paint is, it checks only for a sample, in a
  second test, `theMarkedSurfacesAreWhereTheyAreDrawn`: one drawing each of
  cards (rule off), table, steps and timeline at their defaults, in Vespers,
  widescreen, on a flat ground without grain. There, three pixels inside
  and outside the middle of each of the three cards' four sides are the
  surface and the ground; the table's three head cells' tops, its first
  head cell's left side and last one's right, and the banded row's first
  cell's left side and last one's right (not its middle cell) are the band
  or the surface against the ground; each of the three steps' columns has
  its hairline at its top; and each of the four dots' middles is the
  accent. Other themes, the standard shape, other counts and the lit ground
  aren't checked by pixel. A card moved off its frames fails the matrix.
  Section,
  statement, number, word study and quote draw no surface under their
  frames, and steps down the slide none either; their words lie on the
  ground, which the judge reads.
- **Judged on the softened path.** The test lays each still in as an
  ordinary background block, which Lamp softens, a slight blur, before
  judging the words over it, even at no wash. So "no cover needed" holds on
  that path, which is how a design is drawn until item 8. Item 8 draws
  `design.still` unsoftened, and must run this matrix on that path before
  relying on the result there. Amended 2026-12-01 (0128): read unsoftened
  as a design's still, cards, table, steps and timeline in Vespers and
  Linen, and number in Linen, widescreen, at grain 1 and at 0, need no
  cover once the grain moves only away from the ink (0122, amended); with
  the old grain, steps in Linen needed 0.21. The whole matrix now builds
  each slide's design as `use` gives it (0129, `lamp-bible-macos` 8dee2c9a)
  and is judged on that path: all 166 need no cover.
- **No cover needed, with the shade rule as 0119 and 0122 made it.** The
  plan allowed the shade rule to be tuned until every theme passed, never a
  theme on its own. It needed no tuning: Vespers and the other dark themes
  darken toward their edges, the light themes lighten, and in each the
  words keep their contrast without a cover.
- **A number in the accent stands away from the accent's light.** The plan
  named the risk: accent ink over an accent glow. With the light at its
  default, over the top left, Linen's number needed a cover of 0.29 at
  widescreen. So the number template puts its light over its marks, at
  (0.92, −0.15): a rule of the template's, the same in every theme. Steps,
  whose numbers are also in the accent, passed under the default light on
  the softened path; judged as a design's still and on the JPEG `render_design`
  writes (amended 2026-12-02), they didn't, so the steps template's light
  is out of its numbers' reach, at (0.5, 1.6), well below the slide's foot.
  With the shade turned toward the ink instead, the number needs a cover in
  Harbour and Linen, so the test holds the shade's direction too.
- **Headroom on the written still** (amended 2026-12-02, Codex's second
  round on item 8). The matrix judges each still as `render_design` writes
  it, a JPEG at quality 0.9 by the tool's own encode, and holds every
  frame's words 5% over 4.5:1 there, not only passing: a lossless PNG had
  passed where its JPEG didn't. Steps in Linen, widescreen, with each light
  tried: the default light 0.5% over, four frames covered; (0.92, 1.15)
  4.4%; (0.5, 1.15) 3.2%; (0.08, 1.15) 5.3%; (0.5, 1.6) 7.0%, taken. Quality
  0.95 changed no figure, its stills 294 KB on average against 251 KB, so
  it stays 0.9. The least headroom left is number in Linen, 5.3%, then
  steps in Linen, 7.0%; every other template keeps 90% or more.

## Wrong first

The first run failed one case only, the zigzag timeline's dates above the
line: their frame's bottom edge fell on half a design unit (0.465 of 900 is
418.5), Lamp sets words on whole units, and the words' region lay exactly
half a unit past the surface, which the comparison refused on rounding.
The frame now ends on a whole unit.

Codex's first round on the item found G2 short: the test held each
frame's words inside the frame's own box, not inside what the template
drew, so a card moved off its frames would have passed. The marks and the
two checks above were added for it.

## Rejected

- **A template as a custom element or a page of its own to copy**: 0121's
  shadow-root reason, and a copied page would drift from the kit, where a
  script served by its manifest can't.
- **Frames laid out by CSS grid and read back**: the templates place each
  frame at the rect they state, so the geometry is written once and the
  grid test reads what the template says.
- **Shade tuned per theme**, or a theme left out of the test: a template
  that needs either isn't one an ordinary deck can use.

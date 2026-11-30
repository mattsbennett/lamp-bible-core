# 0065. A slide's own theme is laid over the deck's

Status: Accepted, 2026-11-28. Built (core: `LampPresentationSlideTheme`,
`LampPresentationTheme.applying(_:)` and `ink(on:preferring:)`,
`LampPresentationSlide.drawnTheme(over:)`, the canvas initialiser, the
validator's `slideThemeIssues`, held by `LampPresentationSlideThemeTests`
and `LampSlideTypeRenderTests`; `lamp-bible-macos`: the deck skill's
`validate_deck.py`, `render_deck`'s `plain`, held by
`DeckValidatorAgreementTests` and `DeckToolTests`). Planned by Fable
(`../SlideCompositionPlan.md`, item 4).

## Context

A slide could be set apart only by its ground, `backgroundColor`, and its
words then took whichever of the deck theme's two ground colours read on it
(`LampPresentationTheme.ink(on:)`). A section break in gold words on navy, a
slide in another face, a highlight colour for one slide's comparison: none
could be said. The deck's theme is a whole theme, with an id and three
required colours, so a slide can't carry one as it is.

Shipped iPhones read synced decks. They don't know a new slide key and
ignore it, and they draw the slide on its `backgroundColor` in the deck
theme's ink.

## Decision

A slide may carry a `theme`: a new, wholly optional shape with
`foregroundColor`, `accentColor`, `typeface`, `headingTypeface`,
`highlights` and `type` (record 0066). It is not a `LampPresentationTheme`.

- **The ground stays `backgroundColor`,** beside the theme, never in it. A
  shipped phone that ignores the theme still draws the slide on its ground,
  in a readable ink. The validator checks that ground against the deck's
  theme alone, as before, so a slide that reads only by its own theme is
  warned of. A `backgroundColor` inside a slide's theme is warned of and
  ignored.
- **Laid over the deck's theme once,** in the canvas initialiser
  (`drawnTheme(over:)`), so the words, the tint, charts, maps and clips all
  see one theme. A colour counts only as `#RRGGBB`, a typeface only when it
  isn't blank; anything else leaves the deck's. Highlights join the deck's
  by name, the slide's winning. Type is laid over the deck's value by value.
- **The slide's colours are drawn where they read, the deck's where they
  don't.** The words' colours are chosen from a reading palette
  (`readingTheme(over:)`): the slide's accent and highlights over the
  deck's own foreground and ground. On a plain ground (`groundInk(over:on:)`)
  the slide's `foregroundColor` is drawn where it reaches 4.5:1, else
  whichever of the deck's two reads more; its accent and each highlight
  where they reach 3:1, else the deck's of the same role, else the words'
  colour. Over a picture the slide's colour is offered as a preference
  (`readingPreference`) and checked as a frame's ink is. Merging first and
  choosing after, as first built, left a faint override nothing to fall
  back to: a slide in Lamp Dark's own ground colour drew its words
  invisible (Codex, round 1). Without the preference, a dark red chosen for
  a white ground lost to the deck's near-black, which contrasts more.
  Plain frames and their reports take the same choice, a held chart's
  solid plate over a picture among them (0094).
- **A frame names the slide's colours.** The validators check a frame's
  `ink` and backing `color` against the slide's drawn theme, so a highlight
  only the slide gives is known, and its ink's grounds against the deck's
  two.
- **Lenient decoding.** A theme that isn't an object reads as none
  (`$theme.isUnreadable`), and a value of the wrong shape reads as absent, a
  single highlight included, remembered only so the validator can say so.
  Nothing in a slide's theme is an error.
- **Validators warn, mirroring the theme's checks,** on the slide's ground
  (its own where it is a colour, else the deck's): a colour that isn't one;
  words under 4.5:1; the accent and each highlight under 3:1; a blank
  typeface or a nameless highlight. Swift and the deck skill's Python
  validator warn at the same paths, held by `DeckValidatorAgreementTests`.
  Emphasis may name a highlight the slide's theme gives.
- **The remote's projection keeps it,** since it copies the slide, and
  `render_deck`'s `plain` takes it out with the theme's `type`, as a shipped
  phone draws neither.

## What follows

- **Studio saves it as it is** (edit tracking compares whole slides), but
  offers no way to set it: Deck's, Inverted or Custom is the plan's item 7.
- **Over a picture behind the slide, Lamp's ink still decides:** the
  slide's colours are what it starts from, as the deck's were.
- **The theme's `id` is the deck's.** A slide's theme has no id, and
  switching the deck's theme in Studio leaves each slide's own as written.

- **Left, an edge case: a slide's own words' colour on a laid-out slide
  over a picture** is accepted at the strongest band cover the slide draws
  (`LampPresentationBackdrop.treatment`, where an author's ink is judged).
  An ink that reads at no cover and at full cover alike, such as a mid-grey
  `#757575`, can fall to about 1.2:1 in the half-strength fade of a
  neighbouring band. It takes a contrived mid-grey, and judging each band's
  fade costs real work. Raised by Codex as a P2 in its third round.

## Rejected

- **A whole `LampPresentationTheme` on the slide:** it requires an id and
  three colours, the ground among them, which a shipped phone would never
  read; a slide that set only its accent would have to restate the rest.
- **The ground in the slide's theme:** a shipped phone, which ignores the
  theme, would draw the slide on the deck's ground, and a section break
  would vanish there.
- **Checking the ground against the slide's theme:** a shipped phone
  draws the deck's ink on it.

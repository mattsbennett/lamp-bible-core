# 0123. Vespers Candlelight is core's Vespers under the lit ground

Status: Accepted, 2026-12-01. No code of its own: core's
`LampPresentationTheme.vespers` and `lamp-bible-macos`' `lampKit.ground`
at its defaults (0122). Item 7 of the slide design layer plan
(`../SlideDesignLayerPlan.md`), its fourth commit.

## Context

The plan's item 7 first asked for "Vespers Candlelight" as one built-in
theme: the golden deck's look, which the owner said was fine "to use for
one theme". Checked against the code, core already ships `vespers`
(#241318 / #F7EEE9 / #E39B5C), the golden deck's own theme id, among its
seven built-in themes. What made the golden deck look candlelit wasn't the
theme's colours but the agents' canvas ground: a base of #211117, a glow of
the accent from above the top left, a vignette and grain.

## Decision

**Vespers Candlelight is core's `vespers` theme drawn under the kit's lit
ground at its defaults. No new theme is added, and the kit has no palette
of its own.**

- The lit ground draws from the ground token, #241318 under Vespers, not
  the agents' #211117: a still must not seam against Lamp's own ground, or a
  wash toward it.
- The name isn't shown. Showing it would be one line in core's
  `displayName(of:)`, with the id staying `vespers`, so decks keep their
  theme. The owner hasn't asked for that, so it is left.
- Nothing of item 8 (core's `design` key) is needed for it.

## Rejected

- **A new built-in theme** with the golden deck's colours: it would be a
  second Vespers, and a deck choosing it would gain nothing the lit ground
  doesn't already give every theme.
- **The kit drawing #211117 under Vespers**: a colour of the kit's own,
  which 0121 forbids, and a seam against the theme's ground.

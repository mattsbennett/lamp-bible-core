# 0066. Type is set by role, in layers

Status: Accepted, 2026-11-28; its roles, its `case` and `tracking` bullet
and its `scale` range are superseded in part by 0104, under which subtitles
and captions are labels that take a case and tracking, and `scale` runs to
3.5. Built (core: `LampPresentationTypeTokens`,
`LampPresentationResolvedType`, the canvas's `LampTypeSetting`, the text
measure's weight, tracking and small capitals, the frame width measure, the
validator's `typeIssues`, held by `LampPresentationTypeTests` and
`LampSlideTypeRenderTests`; `lamp-bible-macos`: the deck skill's
`validate_deck.py`, held by `DeckValidatorAgreementTests`). Planned by Fable
(`../SlideCompositionPlan.md`, item 3).

## Context

Every weight, case and spacing on a slide was the role's, fixed in the
canvas: titles bold (a statement heavy, a word medium), subtitles and
passages regular, citations medium, emphasis bold, lines 0.12 of the size
apart. A frame (record 0058) could set where its words go and how large,
not how. The frame's width check measured a citation bold, since the text
measure could only take regular or bold.

## Decision

A theme may carry `type`, by role, and so may a slide's own theme (record
0065) and a frame. Each layer is partial: a value it doesn't give, or gives
as something Lamp doesn't draw, falls back to the layer before, and the
first to Lamp's own type.

```json
"type": { "heading":  {"weight":"bold","case":"none","tracking":0},
          "body":     {"weight":"regular","leading":0.12},
          "citation": {"weight":"medium","case":"none","tracking":0},
          "scale": 1.6 }
```

- **Roles.** A heading is a title, or a column's heading. A citation is a
  citation. Every other passage is body: body, scripture, quotation,
  subtitle and caption.
- **`weight`:** a heading `regular` to `heavy`; body and citation
  `regular`, `medium` or `semibold`. Absent, a role keeps the weight its
  place gives it, so a statement stays heavy and a column's heading bold.
- **Emphasis is drawn bold,** as before. Since a passage and a citation go
  no heavier than semibold, their emphasis is always a step heavier, and
  never rests on colour alone (`LampPresentationTypeWeight.emphasis(as:)`).
  In a heading it stays bold, as it was drawn.
- **`case`** is `none`, `uppercase` or `small-caps`, on headings and
  citations only. It is drawn, not stored: what is saved, read aloud and
  checked against the manuscript is the block's own text.
- **A word slide's word is exempt** from a heading's case and tracking, and
  keeps its medium weight: it is Hebrew or Greek, set as spelled. In a
  frame too, drawn and measured alike (`Placed.isWord`), where it keeps the
  frame's title weight.
- **`tracking`** is in em, clamped to −0.02…0.25, on headings and
  citations. **`leading`** is a fraction of the size, clamped to 0…0.5, on
  body only. **`scale`** is a frame's title size over its prose, clamped to
  1…2.5, in frames only.
- **The defaults are today's look exactly.** No type, an empty type and the
  defaults written out set every block alike, held as values over every
  layout and a composed slide: each role's type, each block's setting at
  every weight and place, a frame's scale, sizes and widest word. Tracking
  is applied only where it isn't zero. Nine slides with no type were once
  drawn pixel-identical to c6d9a7b's; a pixel test was dropped, as the
  second build machine's text drawing varied between early and late
  renders in one run.
- **Measured as drawn.** The text measure takes a weight, an emphasis
  weight, tracking and small capitals, and a frame's width check measures
  each block in its role's type, in the case it is shown in. A citation is
  now measured medium, as it is drawn (0058's thirteenth-round edge).
- **Lenient.** An unknown value reads as absent; a number out of range is
  clamped; a role, or a whole `type`, that isn't an object reads as none.
  Both validators warn of each at the same path, and none is an error.

## What follows

- **Figures keep their own type.** A timeline's dates and events, a
  structure's lines and a map's names are set as before.
- **A custom face given a weight** is drawn by SwiftUI's nearest face and
  measured by CoreText's; for Lamp's system styles the two are the same
  font. A family whose faces the two choose differently could set a frame's
  words a step smaller than it needs.
- **Studio has no type controls yet:** the plan's item 7.
- **Switching the deck's theme keeps its type,** as it keeps its faces.

## Rejected

- **Case on scripture, quotation or body:** uppercase erases the
  difference between LORD and Lord, and small capitals blur it.
- **Scale on plain layouts, for now:** each layout's sizes are tuned
  against its own heading and rule, and a scale there would undo that
  tuning on every existing deck that sets one for its frames.
- **Emphasis a step heavier than a heading:** a bold title's emphasis would
  turn heavy, and a deck with no type would no longer draw as it did.
- **Tracking or leading on every role:** tracked body text reads worse at
  length, and a heading's line spacing is the canvas's to keep tight.

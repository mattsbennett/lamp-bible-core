# 0104. Subtitles and captions are set as labels, and a frame's title up to 3.5 times its prose

Status: Accepted, 2026-11-30. Built (core: `LampPresentationTypeRole.label`,
`LampPresentationTypeTokens.label`, `LampPresentationResolvedType`'s label
falling back to the body, `scales` to 3.5, the validator's `typeIssues`,
held by `LampPresentationTypeTests` and `LampSlideTypeRenderTests`;
`lamp-bible-macos`: the deck skill's `validate_deck.py`, held by
`DeckValidatorAgreementTests`, and Slide Studio's type controls). The slide
design layer plan's loosening 4 (`../SlideDesignLayerPlan.md`). Supersedes
in part 0066's roles, its `case` and `tracking` bullet, and its `scale`
range.

## Context

0066 set type by three roles. Every passage that was not a title or a
citation was body, subtitles and captions among them, and body takes no
case or tracking, since uppercase scripture erases the difference between
LORD and Lord. The owner's golden deck (library deck 3583373A) wanted
small-caps, tracked labels over its columns and sections, and its agents
could get them only by drawing the labels into a canvas background.

0066 also capped a frame's title at 2.5 times its prose. Twelve of that
deck's frames sat at the cap: their titles were as large as Lamp would set
them, not as large as the agents asked.

## Decision

- **A fourth role, `label`**, for subtitles and captions. It takes what the
  body takes (a weight of regular, medium or semibold, and a leading) and a
  case and tracking as a heading does. Scripture, quotations and body text
  stay body, and still take neither.
- **A label is set as the body is until the type gives it its own.** Where
  no layer gives a label a value, it takes the body's weight and leading,
  which is all the body draws. A body's case or tracking, which Lamp never
  draws, is never drawn on a label either. So every deck written before
  this draws exactly as it did.
- **Its own key, not body's case allowed on subtitles.** A deck that once
  wrote `body.case` was warned that it isn't drawn. Letting body's case reach
  subtitles would start drawing it on every such deck. A key of its own keeps
  every old deck as it was, and a phone built before it ignores the key:
  type tokens decode by key and skip one they don't know, so it sets
  subtitles as body.
- **Drawn and measured alike.** Both the canvas and the frame width check
  set a block through `LampTypeSetting`, by its kind's role, so a label's
  case and tracking reach both. The test draws a tracked label in a frame
  as wide as the measure says, and in one 2 units narrower.
- **`scale` runs from 1 to 3.5.** It still sets frames only, still starts at
  1.6, and steps down with the frame's size until its words fit.

## What follows

- **A label in capitals can hold scripture.** A subtitle quoting "the LORD"
  and set uppercase loses LORD against Lord, and small capitals blur it.
  A subtitle and a caption are the author's own words about a passage, not
  the passage, so this is left to the author. The skill says to keep
  scripture out of a subtitle set in capitals.
- **A word slide's transliteration is a subtitle**, so it takes the label's
  case too. Only the Hebrew or Greek word is exempt (0066).
- **A two-column layout's column heading is a heading**, as 0066 has it,
  since the layout sets it as one. A subtitle in a frame, which is where the
  golden deck's labels stood, is a label.
- **Studio shows a fourth section**, "Subtitles and Captions", with weight,
  case, tracking and leading. What it leaves unset shows the body's.
- **The validator's messages changed.** Body's case points to `label`.
  Tracking and leading name labels. The scale range reads 1 to 3.5. The pin
  test's file changed on those lines only.

## Rejected

- **Letting subtitles and captions take body's case and tracking:** it
  would redraw every deck that wrote `body.case` before, warned or not.
- **Case on scripture, quotation or body,** as 0066 rejected it.
- **No upper bound on `scale`:** a frame steps its words down until they
  fit, so past some scale a larger one only shrinks the prose beside the
  title. The plan asked for about 3.5. What the golden deck's agents asked
  of the twelve frames at the cap was not recorded, so whether 3.5 is
  enough for all of them is for the next such deck to show.

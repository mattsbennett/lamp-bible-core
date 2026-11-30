# 0094. A chart in a frame stands on a solid plate over a picture

Status: Accepted, 2026-11-29. Extends 0080: a frame holds the chart its
layout draws beside the words as it holds a picture. Built (core:
`LampPresentationComposedPlan`'s holding with the chart refusal gone,
`LampPresentationFrame.standingAChart`, `ruleHeld(by:reach:)` and
`leastChartSize`, the validator's `heldChartIssues`, the canvas's chart
bound and probe hiding, `LampHeldChartLayout`,
its quiet judgement (`quietMark`, the `quiet` mark) carried to
`LampPresentationChartView` by the frame's ink; held by
`LampPresentationHeldChartTests`, `LampSlideHeldChartRenderTests`, the
held-chart arrangement of `LampSlideSurfaceAgreementTests` and the parity
and remote property tests; `lamp-bible-macos`: the deck skill's
`validate_deck.py`, held by `DeckValidatorAgreementTests`, `render_deck`,
held by `DeckToolTests`, and Studio's Add Chart). Planned by Fable
(`../SlideCompositionPlan.md`, item 8, step 2).

## Context

0080 let a frame hold the still picture a slide's layout draws beside the
words and refused a chart there, with its reason, until it could be drawn
and judged. A chart is not a picture: its bars, labels and figures are ink,
in the slide's colours, and they need a ground to be read on. Over a
picture behind the slide that ground would be the picture, which nothing
measured under the chart.

## Decision

- **Held exactly as a picture is.** The chart refusal is gone, so a chart
  that is the layout's `plan.image` and names a frame is held under 0080's
  rules and refused for 0080's reasons, said in words that name a picture or
  chart. A chart's stray `video` or `clip` plays nothing, so only a picture
  is refused as moving. The parity rule is 0080's, unchanged.
- **Over a picture, on a solid plate.** Where the held block is a chart and
  the slide has a picture behind it, the frame the plan carries is drawn
  with its backing set to a plate filling the frame at full opacity
  (`standingAChart`), its `padding` and `radius` kept but where its rule
  needs more (below), its `color` kept or else `background`. Every reader
  of the drawn frame (its inset, cover, blur, treatment and report) follows
  from that one value. The deck keeps what the author wrote; Studio's
  controls read the stored composition.
- **The picture takes no part in the plate's colour or its ink: the frame
  is read as a plain ground on its plate** (Codex's fourth round, the third
  to find the picture choosing them, ruled by Fable). A held chart over a
  picture behind the slide is told by the plan, not by whether the
  picture's file can be read, so a stage whose still can't be read and a
  remote with no file draw what the Mac does. Its look is core's
  `heldChartLook(in:over:)`: the frame as `standingAChart` draws it, its
  colour `background` where it names none Lamp can read, judged by
  `plainLook(on:theme:lamp:)` in the slide's drawn theme with the slide's
  ink before the deck's (`groundInk(over:on:)`), as every plain frame is
  (0071, 0065). So the backing's colour stands where the frame's ink reads
  on it at 4.5:1, else where Lamp's does; else the plate takes 0071's
  ground that reads best, the first of the theme's background and
  foreground Lamp's ink reads best on, and the ink is chosen again there.
  The ink, its accent and highlights, the cover, the quiet mark and the
  words' marks all come from that look, judged on the plate's colour; the
  picture's treatment is never asked, and no mark is read over the
  picture, a rule's ring among them (below). The validator asks the same
  function and warns where a colour the author named gives way. Before:
  round 3 asked the picture's treatment for a plate it had worked out, which
  a cache miss or a picture that couldn't be read skipped, and the validator
  judged with the deck's inks where the canvas honoured the slide's. Rounds
  0 to 2 let the treatment choose outright, so one frame took a dark plate
  over a black photo and a light one over a white. Round 1's decline of the
  `ink: "background"` case was reversed in round 3: it stands on the plate
  in Lamp's ink, as an unreadable colour name does on the theme's
  background.
- **On the plain ground, no plate.** The chart stands on the slide's ground
  as a laid-out chart does, unless the frame asks for a plate in a colour of
  its own, read as any frame's.
- **Judged as a part of its frame.** The chart says where it stands as words
  do, one bound its whole rect, so its frame always gets a look and an ink,
  and it is hidden with the words when probing, being ink, not surface. Its
  ink is judged at 4.5:1 and its accent at 3:1 on the plate, or on the
  ground. A rule stands by the caption alone, so core's reach rule holds as
  written. The slide's backdrop summary leaves chart frames out: their plate
  is solid whatever the picture, and would otherwise always be the most
  covered, and set off `render_deck`'s "covered at" note.
- **Quieter text only where it reads.** A chart draws its secondary text
  (sources, details, keys, notes) at 0.65 to 0.8 of its ink. One more
  judgement decides whether that text stays quiet: the ink at 0.65 on the
  darkest ground quiet text stands on, the flat colour under the chart
  tinted 9% toward the ink as an empty chart's placeholder panel is, at
  3:1, the rule an accent keeps (the panel, from Codex's first round:
  light quiet ink on mid-grey read 3:1 on the ground and 2.6:1 on the
  panel). The frame's ink carries the answer to the chart. Every built-in
  theme keeps it quiet: on the panel parchment's reads 4.3:1, the least,
  harbour's 4.5, linen's 4.8, the dark themes' 5.5 to 6.6. A theme whose
  quiet ink falls short draws it in the full ink. Faint bars and a grid's
  pale steps are data steps, and stay unjudged.
- **The plate holds the rule** (Codex's fifth to seventh rounds, ruled by
  Fable). Over a picture, a held chart's frame with a rule stands on a
  plate whose padding is at least the rule's reach (twice 16 units and its
  weight, 38 by default, so at most 48) and whose radius is no more than
  the padding leaves past it (`ruleHeld(by:reach:)`). Words are clipped to
  the room inside the padding, and the ring reaches at most the reach past
  them, so the rule and its ring lie on the plate whatever the caption's
  width, alignment, overflow or direction; a test checks every weight,
  padding, radius and edge. The rule is judged on the plate alone, the
  same over a photo, with no file and over a playing video; in a frame
  under about 100 units, where the padding can't be the reach, it isn't
  drawn. A frame so small that none of its ink is left inside its
  padding still stands on its plate, laid from the frame's place (Codex's
  eighth round). The default padding of 24 left a default rule's ring 14 units off
  the plate on every frame, which is why rounds five to seven each found
  another case of the ring judged over the picture.
- **Three warnings, in both validators.** Over a picture, a held chart's frame
  naming a backing `form`, `fit` or `opacity` is told they are not read,
  given or unreadable, in place of the advice any frame gets of them (an
  unknown form, a fit on a shade, an opacity out of range), which would ask
  for a plate it already stands on. A ruled frame whose plate's padding
  grows or radius is cut to hold its rule is told both as drawn. A frame
  whose room inside its padding, as drawn (the plate's over a picture, 24
  design units unless the backing gives another or the rule needs more),
  is narrower than 0.36 of the slide, a standard slide's
  side slot, or lower than 0.64 of it is told the chart's type is set for
  the room a layout gives one: the chart ignores the frame's `size`, and its
  labels crowd below that. The room is measured on the deck's own grid, as
  the canvas lays the frame out: 1,600 units across a widescreen slide,
  1,200 a standard one (Codex's second round). Down, it is the lowest chart
  slot a layout gives, measured from a render of each (Codex's eighth
  round; it was 0.5 until then): title-and-body's, 574 of 900 rows (0.64),
  where blank, scripture and quotation give 716 (0.80) and image 630
  (0.70); across, their side slot is 620 of 1,600 and 440 of 1,200, about
  the 0.36 kept.
- **The report's `askedColor` reads `background`** where the author named
  none, since that is what the drawn frame asks; the report carries no
  treatment, there being none of the picture's. Keeping the stored value
  would cost a second frame on the plan's placed frame for a field only the
  report reads.

## What follows

- **Studio's Add Chart** applies 0084: offered only where the slide it makes
  draws the new chart, loses nothing drawn and keeps every words block where
  it stands, tried unframed, then in each drawn frame in order. Where it is
  withheld, Studio says what the first way that draws the chart would hide
  or move, else the unframed chart's reason. That holds on laid-out slides
  too, where a layout with no place beside the words, or one already taken,
  used to take a chart nothing drew.
- **Words stay where they stand** (Codex's first round): an edit Studio
  offers keeps each words block the slide draws in the frame it is drawn
  in, and each caption crediting the block it credits; one following its
  own picture to a new place stands where it did. Adding a chart could take
  the frame opening words had fallen into, pushing them into the next, and
  could make a photo's credit the chart's caption. The check
  (`SlideStudioPictureChoices.displaced`) holds Add Chart and 0084's picture
  choices alike: a second picture behind the slide put beside the words
  would take the first's credit as its caption. A caption drawn as words of
  its own that would become the new chart's caption counts too (Codex's
  sixth round): on a stepwise slide it would arrive with the chart, not on
  its own click. A caption counts as a
  credit only where it credits a picture or chart the slide draws: on a
  blank slide with neither, the layout takes it as its caption but nothing
  draws it, so a chart added after it may take it (Codex's second round).
  The plan says which caption that is (`captionUndrawn`, a blank slide's
  with no picture or chart at all), and `drawn` and the reveal leave it
  out, and it is among `ignored`, so the slide, the validator and
  `render_deck` say it isn't drawn (0058; Codex's eighth round): an image slide with no picture draws its caption under the
  placeholder, so Add Chart there would take words already shown
  (Codex's seventh round).
  Each slide's plan is read once for both checks (`Reading`), since a
  credit asked block by block rebuilt the plan for each, and where each
  block stands is read from one pass over the frames (Codex's third round).
- **A new picture never takes a held chart's place.** Add Content's Picture
  puts it behind the slide where a chart fills the place beside the words,
  drawn there or taking the still behind; where the picture behind plays a
  video, Picture is withheld with what is said of a picture the slide
  doesn't draw, as 0084 offers a picture only where it is drawn. A movie
  already took the picture behind's place (Codex's third round).
- **The skill** tells an agent a chart may stand in a frame of its own where
  the layout draws it beside the words, on a solid plate over a picture in
  the theme's background unless `backing.color` names another, with
  `padding` and `radius` read, the padding grown and the radius cut to hold
  a rule, and `form`, `fit` and `opacity` not, the frame's `size`, `align`
  and `anchor` its caption's, the caption set in what the chart's room
  leaves, and the frame at least the room a layout gives a chart inside its
  padding.
- **The agreement test's known list grows by five,** the same five as the
  held picture's arrangement: the ruled frame beside the chart's on the busy
  picture. None is the chart's own.
- **Left: a chart its layout draws over a picture is still unjudged.** It
  stands in the layout's side slot over the picture, in the slide's ink.
- **Left: Add Chart's withheld reason is the menu item's help** (Codex's
  first round): hover shows it and VoiceOver reads it as the hint, as for
  0084's withheld picture choices. Wrong, found 2026-11-30 (Codex's second
  round on item 8's step 4): macOS shows no tooltip on a disabled menu
  item. The reason is now the item's subtitle (0084).
- **Left: a held chart's accent isn't judged on the deck's own ground**
  (Codex's second round). On a slide with no ground or theme of its own,
  every word takes the deck theme's colours unchosen, as a laid-out chart
  does, and the validator already warns of a theme accent under 3:1 on its
  background.
- **Not a defect: a held chart's rule refused for reaching a frame over a
  picture** (Codex's eighth round). The reach refusal reads the stored
  frames, so whether a chart is held never turns on a picture being behind
  the slide; it is said with its reason, nothing is lost, and on a plain
  ground the rule does reach that far.
- **Not a defect, checked: a rounded plate leaving picture under the chart**
  (Codex's second round). A backing's radius is drawn at most its padding,
  so the chart's room, inset by the padding, lies wholly on the plate, the
  corner's curve within the padding; with `padding: 0` the plate is square.
  A render test reads the plate at each corner of the room.
- **The chart's room comes first** (Codex's fifth to seventh rounds, ruled
  by Fable). The caption is offered what the room a layout gives a chart
  (`leastChartSize`, 574 of the slide's 900 rows down) leaves of the frame
  inside its padding, and takes the largest of its sizes that fits that,
  else its smallest at its natural height, cut only at the frame; the
  chart takes exactly what is left, its bound that room
  (`LampHeldChartLayout`, one budget for the layout and the fit's probes).
  A priority stack had reserved the chart's whole least size first, so a
  long caption was pushed past the frame's foot and cut. A frame's fit
  report (`LampPresentationFrameFit.chartRoom`: `enough`, `frameTooSmall`
  or `captionTakesIt`) says whether the chart has that room on the
  slide's own grid: a frame too small whatever its caption, a frame with
  no caption among them, or a caption that at its smallest still takes the
  chart's least room, read back from the room the chart is drawn in. Its
  size is the largest that fits the budget, and it overflows only where
  that runs past the frame. `render_deck` says which, advising on the
  caption only where the caption is the cause. A held picture's caption is
  still fitted first (0080): a picture scales whole into any room, while a
  chart's type is set for a layout's room and crowds in less.
- **Left: a caption shrunk for the chart's room is silent.** `render_deck`
  notes a frame's words set small, but not a caption, which is small by
  design (`readingSize`), so a long caption set at the smallest size beside
  a chart is not called out unless it still takes the chart's room.
- **A bar chart's ranking note has its own room** (Codex's sixth round): a
  bar chart shares its height between its rows, its key and the note,
  where the note had been laid after rows sized for the whole height and
  ran past it. One view draws a laid-out chart and a held one, so this
  holds on a layout too.
- **A rule's ring stays clear of a rounded plate's corner**: the radius is
  no more than the padding leaves past the ring, so the corner's cut lies
  outside it (Codex's fifth to seventh rounds), as above.
- **A backing colour Lamp can't read is overruled** on a held chart's plate:
  the plate is the background, and the report says the colour was
  overruled and unread (`colorUnread`), so its asks aren't called used. A
  colour given as something that isn't a name, such as a number, is
  rejected and stays said to be through the plate's rebuilt backing
  (Codex's sixth round). No colour named is the background asked for, and
  isn't. Its verdicts leave
  the name to the validator, which says it isn't a colour Lamp knows,
  rather than calling it one that doesn't read here (Codex's fifth round).
- **Left: a share chart with many slices on one side can lift its first
  labels above its area** (Codex's eighth round). Its labels on a side are
  spaced a line apart and lifted to fit the last, so six on one side
  (slices of 90, 2, 2, 2, 2, 1 and 1, with details) need more height than
  a held frame of the least room gives, and more than title-and-body's own
  chart slot. It is a limit of the share chart, not of the frame; a least
  height each kind of chart states for its own content is the likely fix,
  with the chart work to come. SwiftUI can't measure it for them: four of
  the five kinds draw into whatever height they are offered.
- **The room is asked in one place** (2026-11-30, the composition plan's
  item 8, step 4): `LampPresentationFrame.givesAChartItsRoom(overAPicture:
  aspectRatio:)` is the size warning's question, and Studio's Frame menu
  offers a chart no frame that fails it (0084). Add Chart passes such a
  frame over, and where every frame that would draw the chart fails it,
  is withheld saying the frame is smaller than a layout's room for one.
  The room may fall short by `chartRoomSlack`, a thousandth of a design
  unit, the slack the canvas's fit report already allowed, so a frame of
  exactly the room isn't refused for floating point (0.41 of 1,200 less
  60 is 431.99999999999994; Codex's second round on it).
- **A caption in the frame counts** (Codex's third round on item 8's step
  4). A chart's caption under it takes the room above it and its own
  lines out of the frame before the chart is drawn (`LampHeldChartLayout`),
  so a frame of the room exactly crowds the chart. The validator stays on
  the frame's size alone: it can't measure text, and a short captioned
  frame is caught by `render_deck`'s fit report (`captionTakesIt`), which
  measures the caption as drawn, a longer caption too. Studio withholds
  such a frame by measuring one line: `LampHeldChartCaption` gives the
  room above the caption, the canvas's own `pictureGap`, and one line of
  it at the smallest size a frame draws a caption at (14), measured with
  CoreText as the canvas measures a frame's words and rounded up; Studio
  asks it, after the frame's size, wherever the caption will stand under
  the chart in that frame. A render test holds it to what the canvas
  draws: within a unit and a half above a one-line caption at its
  smallest, and the fit report says enough at a layout's room past it and
  too little two units lower. One line whatever its breaks: a caption's
  hard line breaks are measured as spaces, so one written over lines asks
  the least a caption takes as any other does, the drawn caption keeping
  them (Codex's fourth round). It is asked on the main actor, as the
  canvas measures: after the rebase onto the Studio fixes a test run hung,
  Studio's choices measuring on the cooperative pool setting up the first
  `NSFont` (whose `+initialize` posts a defaults change that SwiftUI's
  observer takes its update lock for) while an `ImageRenderer` test on the
  main thread held that lock and waited on the font class.
- **Left: the quiet judgement is at 0.65 alone.** Mixed toward a ground of
  another hue, the ink's contrast need not rise with its share, so 0.7 could
  in principle read a little worse than 0.65; no built-in theme comes near
  either edge.

## Rejected

- **A see-through plate:** a grid's and a ring's tints are the count, and
  laid over a picture they would read as other counts.
- **The picture choosing the plate's colour:** Lamp's own choice takes the
  ink pair needing less cover, which under a solid plate is arbitrary and
  would differ from slide to slide.
- **Bounds per label:** a ring's labels are drawn in a `Canvas`, with no
  views to anchor, and one flat surface under the whole chart makes its
  rect enough.
- **Asking the picture's treatment for the plate** (rounds 0 to 3): the
  treatment chose a plate or an ink by the cover the picture needed, so a
  colour no ink read on, or an ink that didn't read under, went to the
  picture's choice; and asked for a plate already worked out, it was still
  skipped on a cache miss or where the picture couldn't be read, so the
  stage, a remote and the Mac could differ.
- **A rule that can stand off the plate** (rounds five to seven): judged
  over the picture where its ring left the plate, and over the ground with
  no picture to read, it took another colour over each picture and on each
  machine, and every round found a ring case the last had missed.
- **The plate past its frame,** to hold a rule's ring outside it: 0071
  keeps a backing within its frame, so it never lies under another frame's
  words, and the cover is clipped to it.
- **Caption-first for a chart,** as for a picture: the caption took its
  size before the chart, which then had what was left, crowding or cut
  below the room its type is set for.

# 0080. A frame holds the picture its layout draws beside the words

Status: Accepted, 2026-11-29. Supersedes in part 0058's "Words only"
bullet: a composed slide may now draw the still picture its layout draws
beside the words, in a frame. Built (core: `LampPresentationComposedPlan`'s
`Placed.picture`, `heldPicture`, `pictureCaption`, `refusals` and
`undrawnMessage(for:)`, `LampPresentationFrame.overlaps(_:)` and
`withRuleReach`, `LampPresentationFrameRule.reach`, the canvas's
`heldPicture(unit:)`, held by `LampPresentationHeldPictureTests`,
`LampSlideHeldPictureRenderTests`, the held arrangement of
`LampSlideSurfaceAgreementTests` and the remote property test in
`LampPresentationCompositionTests`; `lamp-bible-macos`: the deck skill's
`validate_deck.py` and `render_deck`'s notes, held by
`DeckValidatorAgreementTests` and `DeckToolTests`). Planned by Fable
(`../SlideCompositionPlan.md`, item 8, step 1).

## Context

0058 let a composed slide draw words in frames and one picture behind
them, and nothing else, so that its stored layout and its arrangement never
drew different things: a chart or a picture beside the words was carried
and not drawn. An agent who wanted a photograph beside a verse on a slide
of its own design had to bake it into the background, where a phone that
draws the layout lays the layout's words over it.

The parity 0058 bought was one-way. It stopped the arrangement drawing what
the layout doesn't, which is what this record keeps.

## Decision

**A frame holds the still picture the slide's layout draws beside the
words, and only that one.** The picture names its frame with `frame`, as
words do: no new key, enum value or schema change, so a phone that knows no
composition decodes the slide as before and draws the same block beside
its words, since that is what the layout's picture beside the words is.

- **The parity rule.** An arrangement draws a picture only where its stored
  layout draws that same block. By construction: the only block a frame can
  hold is the layout's `plan.image`, and the title, closing and two-column
  layouts have none. What the layout draws and the arrangement doesn't is
  warned of, as before, now with why.
- **Held only where nothing else can lie over it.** A frame holds the
  picture where no words but the picture's own caption stand in it (no block
  names it, and words that name no frame never fall back into it), no other
  drawn frame overlaps it, no other frame's rule can reach into it nor its
  own rule into another frame, and, until the plan's step 3, the picture
  plays no `video` or `clip`. Its own rule stands by its caption and is
  judged on what lies under its own frame, so where it reached a
  neighbour's plate it would be judged off the surface drawn under it
  (Codex); refusing the hold keeps one rule for every frame's rule, where
  keeping that one ring inside its frame would make a second. A rule is
  drawn only beside words, so its reach counts only where its frame draws
  some as the blocks are placed with the picture held: not the picture
  frame's rule with no caption in it, nor an empty neighbour's (Codex's
  second round, after its first found the check too lenient). A rule's
  reach is twice its gap and its weight (`LampPresentationFrameRule.reach`,
  48 design units at the heaviest), taken across on a standard slide's
  1,200 units and down on 900, so it holds at either ratio. Frames whose
  edges meet only touch: edges within `LampPresentationFrame.tolerance` of
  each other (a tenth of a design unit or less), since 0.1 and 0.2 add to
  more than 0.3; the validator's warning of overlapping covers asks the
  same question (`overlaps(_:)`). Otherwise the
  picture stays in `ignored`, exactly as before, with a `Refusal`.
- **Why is said once.** Each picture or chart left out carries its reason
  (`refusals`): it names no frame, a frame the slide doesn't draw, a frame
  words would share, one another frame overlaps or a rule reaches, its own
  rule reaches another frame, it moves, it is a chart, it is not the layout's picture, or the layout has
  none. `undrawnMessage(for:)` words it, and both validators and
  `render_deck`'s notes say it; the deck skill's Python validator mirrors
  the rule, held by `DeckValidatorAgreementTests`. A picture or chart naming
  a frame is no longer told that "only words are placed in a frame"; a
  picture behind the slide naming one is told it fills the slide, and on a
  slide with no frame Lamp draws, that its frame is not read, the layout's
  own warning saying whether it is drawn. A block naming a frame the slide
  doesn't draw is told the frame it went to (`home(of:)`), and a held
  picture's caption that it stands under its picture.
- **Drawn as a layout draws it.** Whole (`scaledToFit`), with the layout's
  rounded corners and placeholder, placed in the frame by its `align` and
  `anchor` together with its caption, through one internal `heldPicture(unit:)` returning `AnyView`
  around the layout's private drawing (Swift 6.4.2's iOS Release silgen
  crash). Its caption stands directly under the picture as drawn, not at
  the frame's foot, as the frame's words, fitted first with the room above
  it counted, so the frame's fit report is what is drawn: 16 design units,
  or the frame's own rule's reach where it has one, so that rule and its
  ring never lie over the picture.
- **The caption stays the picture's.** The layout's caption for that
  picture goes under it where it names no frame or the picture's, or stands
  in another frame it names, and either way is the picture's caption
  (`pictureCaption`): `credit(of:)` answers it, `layoutReading` keeps it a
  caption, and it is no step of a reveal, as on the layout. The credit at
  the slide's foot doesn't exist on such a slide, as a layout has none.
- **Readability is untouched.** `judge` needs nothing new, since no other
  mark can lie over a held picture: frames are disjoint, covers are clipped
  to their frames, rules are kept off by the reach, the foot credit doesn't
  exist and the caption is ordinary words in the frame, judged over the
  picture behind it. The agreement test's probe now hides only the words
  and the credit, not the held picture, so a mark over it would be read
  back; its held arrangement, a ruled frame at each backing beside a
  captioned picture frame, at both ratios, right to left and mid-reveal,
  finds no disagreement of the picture's.
- **What a slide draws is still asked in one place.** `pictureBeside`,
  `drawsPictureBeside`, `credit(of:)` and `home(of:)` answer for a held
  picture, so Studio places a new picture by core: beside the words of an
  arranged slide that holds one, taking a held still's place as on a laid
  out slide, and never a movie there, which a frame doesn't play. A held
  still offers no video or clip of its own, which would leave the slide
  drawing neither, and says to add the movie behind the slide; and its
  Placement offers "Beside the text" wherever core would hold it beside
  the words again (`offersBeside`), so moving it behind the slide can be
  undone with the same control, while `drawsPictureBeside` stays what the
  slide draws now.
- **Missing files.** A held picture's missing file is a problem of the
  slide's in `render_deck`'s notes and in both validators, said to be drawn
  as a placeholder only where the frame leaves it room, since its caption
  may leave none.

## What follows

- **Charts and moving pictures wait.** A chart in a frame is step 2, on a
  plate filling its frame and judged as a mark; a held picture that plays a
  video or clip is step 3. Until then each is refused with its reason.
- **Studio can't yet give the picture a frame.** Its Frame menu is for
  words; opening it to the layout's picture is step 4, as is the survey's
  echo of the held frame. An agent's arrangement is drawn and edited in
  Studio as any other.
- **Left: a caption that fills the frame leaves the picture no room.** The
  caption is fitted first and the picture takes what is left, which can be
  nothing; `render_deck` shows it. Size the frame for both.
- **Left: the reach is conservative at 16:9.** A frame is grown by 48/1,200
  of the slide's width at the heaviest rule, where 48/1,600 would do on a
  widescreen slide; a picture's frame placed closer than that to a ruled
  frame is refused at either ratio. Taking the ratio would make whether a
  slide holds its picture depend on the deck's shape.
- **The agreement test's known list grows by five** at the held
  arrangement's ruled frame over the busy picture: three of the thin rule's,
  as before, and two of a short citation's accent over fine detail, each
  the same with the picture left unframed and so not held.

## Rejected

- **Baking the side picture into the background:** a phone that draws the
  layout lays the layout's words over it, and a chart can't be baked (its
  values are Lamp's, and are overwritten on import).
- **A new key or placement value:** a value a shipped phone doesn't know
  fails the deck there, and `frame` already decodes on every block.
- **Words over a held picture:** judging them needs the full surface model,
  layers composited under one mark, which waits.
- **Holding what the layout doesn't draw:** the arrangement and the layout
  would draw different pictures, the one thing 0058's parity forbids.
- **More than one held picture:** a layout draws one beside its words, so a
  second could only be the arrangement's own.

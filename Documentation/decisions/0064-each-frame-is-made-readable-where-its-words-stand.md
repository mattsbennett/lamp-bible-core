# 0064. Each frame is made readable where its words stand

Status: Accepted, 2026-11-28. Built (core: `LampPresentationFrameBacking`,
`LampPresentationFrameRule`, a frame's `ink`, the treatment's `Preference`,
the canvas's `composedWords`, the validator's `readabilityIssues`, held by
`LampPresentationFrameReadabilityTests` and
`LampSlideFrameReadabilityRenderTests`; `lamp-bible-macos`: the deck skill's
`validate_deck.py`, `render_deck`'s `frames` and its overruled-ink notes, held
by `DeckValidatorAgreementTests`). Planned by Fable
(`../SlideCompositionPlan.md`, item 2), on 0058's frames.

## Context

0058 let an agent place a slide's words in frames, but left their colour and
cover as a layout's: one ink for the whole slide, chosen over every word on
it, and the picture covered in bands the full width of the slide behind each
passage. Two frames over a dark and a light part of a picture took one ink
between them, and a frame in a corner darkened a strip across the picture
it was placed to leave clear. An agent couldn't ask for a panel, a rule or a
colour: the deck skill told it not to choose text colours at all.

## Decision

On a composed slide each frame is read where its words stand. A slide drawn
by its layout keeps its bands, unchanged.

- **An ink and a cover per frame.** Each frame's words are measured over the
  picture under them alone (`LampPresentationBackdrop.treatment`, as for a
  layout), and drawn in the ink that measure chose. A credit at the slide's
  foot is a frame of its own. Words a frame cuts off are still not read
  under, and the cover lies only behind words the reveal has brought in.
- **The cover is local.** It lies around the frame's words with the
  backing's padding (24 design units by default), not across the slide. A
  shade fades out over 24 units past that; a plate's edge is sharp, with the
  backing's radius.
- **A `backing` the agent may ask for, never less than reading needs.**
  `form` is `auto` (blur and scrim only where the measure needs them, as
  before), `shade` (always blurred, and covered at least by
  `scrimMargin`) or `plate` (a panel). A plate is drawn at
  max(need + `scrimMargin`, `opacity` ?? 1), so solid unless asked for less.
  `opacity` is a floor under the measure for every form. `fit: text` hugs the
  words, measured over every part of a revealing slide so the plate is one
  size from the first step and grows when Studio lengthens the words;
  `fit: frame` fills the frame, with the padding laid outside it so the
  words don't touch its edge.
- **A named colour is checked, never trusted.** A frame's `ink`, and its
  backing's `color`, are a `Preference` beside the treatment's own two
  options. The scrim is the backing colour where one is named, else the
  theme's ground that contrasts more with the ink (and the ink, where only a
  colour is named, the ground that reads more on it). It wins only where the
  ink reaches 4.5:1 against the scrim and the frame's words reach the target
  at a cover short of hiding the picture; a plate may be solid. Otherwise
  Lamp's choice stands, the treatment says so (`usedPreferred`), and the
  plate or scrim is Lamp's too, since its ink was chosen against it. The
  accent and highlights are held to 3:1 against the chosen scrim, as before;
  a video is judged over every grey (`overAnything`), as before.
- **On a plain ground** a named ink is checked against the slide's ground,
  or a plate's colour laid on it, and the theme's ink that reads is used
  where it fails (`LampPresentationFrame.ink(on:theme:)`). Only a plate with
  a named colour is drawn there: a shade, or a plate in the ground's own
  colour, would cover nothing.
- **A `rule`** is a bar in the frame's resolved accent, sized from all its
  words, so it doesn't grow as they arrive: beside them on the leading side
  (the right, right to left), or above or below them, 16 units off. It is
  shown with the frame's first part.
- **Lenient, and written back.** A frame's `ink`, `backing` and `rule`, and
  each backing and rule field, decode as 0058's fields do: an unknown word
  draws the default, a value of the wrong type reads as absent and is
  remembered as unreadable for the warning, and every field is written back
  by `encode(to:)`, so Studio's re-save keeps them. Out-of-range numbers are
  drawn at the nearest in range.
- **Both validators warn, never error,** of an unknown `form`, `fit` or
  `edge`, a number out of range, an `ink` or `color` that is neither a
  theme colour's name nor `#RRGGBB`, and a named ink that reaches 4.5:1 on
  neither of the theme's grounds. A highlight's name compares canonically in
  both, as Swift's strings do.
- **`render_deck` reports each frame** (`frames`: ink, accent, scrim, cover,
  form, contrast, the ink asked for, and whether it was overruled), and says
  "Frame 'x' asked for ink #…, which doesn't read here, so Lamp used #…".
  Its slide-wide `background` is the most covered frame's.

## What follows

- **The agent may name and ask, and Lamp guarantees readability.** The deck
  skill no longer forbids naming a colour; it says Lamp checks it.
- **A frame's words share one ink and one cover**, at the most any of its
  blocks needs. A frame whose title and body lie over very different parts
  of a picture is covered as its harder part needs; two frames are the
  remedy.
- **A rule may stand outside its frame**, beside the words; at the slide's
  very edge it can run off it. The drawing shows it.
- **The credit** is covered as `auto`, with the default padding.
- **A plate's accent is checked at the least cover**, as every accent is,
  not at the plate's own: over a busy picture a rule or citation on a dark
  plate can fall back to the words' colour though the accent would read on
  the plate itself.
- **Studio's controls** for backing, rule and ink, and its "Not readable
  here" line, are the plan's item 7.

## Rejected

- **A `none` backing:** the agent could then lower the cover below what the
  words need, and readability is Lamp's guarantee, not a choice.
- **An unchecked ink:** a colour that reads over one picture is lost over
  another, and the agent can't see a video's frames before they play.
- **Outline and shadow:** the measure is contrast cell by cell against what
  lies behind the words; it has no way to judge a stroke's or a shadow's
  help, so Lamp couldn't promise they read.
- **Keeping the bands on composed slides:** they darkened the picture the
  author placed the frame to leave clear, and gave two frames one ink.

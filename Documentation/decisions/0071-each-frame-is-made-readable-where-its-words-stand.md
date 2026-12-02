# 0071. Each frame is made readable where its words stand

Status: Accepted, 2026-11-28; its warning of an overlapping cover from
"any frame over a picture" is superseded in part by 0106, under which the
validators warn only of a backing that always lays a cover, and
`render_deck` notes a cover Lamp laid of itself; amended 2026-12-01 by
0128: a design's still is neither softened under the words nor read
softened; and by 0131: a cell is read as every tone between its extremes,
covered, over its tones or between its corners; and 2026-12-02, Codex's
fourth round on item 8: each ink is solved at the cover its form draws.
Built (core: `LampPresentationFrameBacking`,
`LampPresentationFrameRule`, a frame's `ink`, the treatment's `Preference`,
the canvas's `composedWords`, the validator's `readabilityIssues`, the
treatment's `verdicts` and the canvas's `LampFrameTreatmentsPreference`,
held by `LampPresentationFrameReadabilityTests`,
`LampSlideFrameReadabilityRenderTests` and `LampFrameVerdictsTests`; `lamp-bible-macos`: the deck skill's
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
- **The cover is local, and kept within its frame.** It lies around the
  frame's words with the backing's padding (24 design units by default),
  not across the slide, and is cut at the frame's edge, so one frame's
  backing never lies under another frame's words. A shade's or a plate's
  words stand in from the frame by the padding (`wordsInset`), so the
  padding lies inside it, held to what leaves the words a unit of room
  (`wordsInset(onGrid:)`), so a frame too small for its padding is still
  the frame declared. A shade fades out over 24 units past the padding;
  a plate's edge is sharp. The radius is held within the padding, so a
  rounded corner never cuts away the cover under the words.
- **A `backing` the agent may ask for, never less than reading needs.**
  `form` is `auto` (blur and scrim only where the measure needs them, as
  before), `shade` (always blurred, and covered at least by
  `coverMargin`) or `plate` (a panel). A plate is drawn at
  max(need + `coverMargin`, `opacity` ?? 1), so solid unless asked for less
  (`LampPresentationBackdrop.drawnCover`). `opacity` is a floor under the
  measure for every form. `fit: text` hugs the words, measured over every
  part of a revealing slide so the plate is one size from the first step
  and grows when Studio lengthens the words; `fit: frame` fills the frame.
- **A named colour is checked, never trusted.** A frame's `ink`, and its
  backing's `color`, are a `Preference` beside the treatment's own two
  options. The scrim is the backing colour where one is named, else the
  theme's ground that contrasts more with the ink (and the ink, where only a
  colour is named, the ground that reads more on it). It wins only where the
  ink reaches 4.5:1 against the scrim and the frame's words reach the target
  at a cover short of hiding the picture (a plate may be solid), and still
  reach it at the cover drawn: more of a scrim can lower an ink's contrast,
  as a white shade fades grey words over black. Each ink, the author's and
  Lamp's own, is solved so (`leastScrim(for:over:scrim:drawn:)`): its
  cover is the least at which its words read both at that cover and at
  the cover the form draws for it, and no cover counts as none only where
  none is drawn. "Short of hiding the picture" is the cover drawn: a shade
  drawn whole hides it. Where neither ink reads, both are drawn whole and
  the frame is said to be short, and where the ink asked was replaced, by
  `replacedShort`. Otherwise Lamp's choice
  stands, and the plate or scrim is Lamp's too, since its ink was chosen
  against it. The treatment says which was overruled, the ink or the
  colour, each apart (`inkOverruled`, `colorOverruled`), since Lamp's choice
  may be one of them. The accent and highlights are held to 3:1 against the
  chosen scrim at the cover drawn; a video is judged over every grey
  (`overAnything`), as before.
- **On a plain ground** (`LampPresentationFrame.plainLook(on:theme:)`) a
  named ink is checked against the slide's ground, or a plate's colour laid
  on it, and the theme's ink that reads is used where it fails. A plate is
  raised from its opacity as far as an ink needs to read on it, the named
  ink first; where no opacity lets any ink read on its colour, the colour is
  overruled for the theme's ground that reads best. Only a plate with a
  named colour is drawn there: a shade, or a plate in the ground's own
  colour, would cover nothing. A held chart's solid plate over a picture is
  judged the same way, on the plate (0094).
- **A `rule`** is a bar beside the words, sized from all of them, so it
  doesn't grow as they arrive: on the leading side (the right, right to
  left), or above or below them, 16 units off, shown with the frame's first
  part. It is coloured where it stands: the theme's own accent where that
  keeps 3:1 over the picture and cover under the rule, else the frame's
  accent, else the words' colour; the frame's may have given way for a
  plate the rule stands outside.
- **Lenient, and written back.** A frame's `ink`, `backing` and `rule`, and
  each backing and rule field, decode as 0058's fields do: an unknown word
  draws the default, a value of the wrong type reads as absent and is
  remembered as unreadable for the warning, and every field is written back
  by `encode(to:)`, so Studio's re-save keeps them. Out-of-range numbers are
  drawn at the nearest in range.
- **Both validators warn, never error,** of an unknown `form`, `fit` or
  `edge`, a number out of range, an `ink` or `color` that is neither a
  theme colour's name nor `#RRGGBB`, and a named ink that reaches 4.5:1 on
  neither of the theme's grounds, and of a frame whose cover overlaps
  another drawn frame, since a frame's cover is kept only within its own:
  one with a backing, or any frame over a picture, where Lamp lays its own. A
  highlight's name compares canonically in both, as Swift's strings do.
- **`render_deck` reports each frame** (`frames`: ink, accent, scrim, cover,
  form, the contrast at that cover, the ink asked for, and which of the ink
  and the backing colour was overruled), and names only what was: "Frame
  'x' asked for ink #…, which doesn't read here, so Lamp used #…", or the
  same of its backing, or of both. An ink kept because the theme has none
  that reads better is not called replaced: the note says it falls short,
  and is said to be kept only where the ink named is the colour drawn; a
  name Lamp couldn't read leaves the shortfall Lamp's own colour's.
  Its slide-wide `background` is the frame covered most as drawn.
- **What became of a frame's asks is said once.** A frame's treatment
  gives its `verdicts`: its ink replaced, its ink a name Lamp doesn't know
  with a colour that reads drawn instead, the slide's inherited ink
  replaced, its backing colour replaced, its own ink or the slide's kept
  short, a rule short, each with the colours and contrast to say it. A
  backing replaced is replaced by a colour, or by nothing where Lamp drew
  no cover at all, and is never named by a colour it didn't draw. An ink
  kept short is said whatever became of the backing. `render_deck`'s notes and
  Slide Studio's lines are both worded from them, so the two can't tell an
  author different things about one frame.
- **The canvas publishes its frame treatments** as a SwiftUI preference
  (`LampFrameTreatmentsPreference`), kept by the slide's id, as well as
  through `reportsFrameTreatments`. The id makes a copy of a slide, drawn
  alike, news to a reader that keeps only what changes, and two canvases
  under one reader keep their frames apart. That closure is called while the canvas is
  drawn, where a view around it can't set state; a preference is read once
  the drawing has settled (`onPreferenceChange`).
- **A frame's treatment is remembered by its whole request,** its form and
  floor with its colours, since they set the cover the words are checked
  at.

- **Lamp draws the surface it judged (the revision after five review
  rounds, narrow).** Readability had judged one surface and drawn another
  eight times over. Every mark's colour (words, accent, highlights, rule,
  credit, a layout's bands) is now judged once (`judge`), on the surfaces
  recorded with it, and the treatment reports the cover its own checks
  used (`judgedOpacities`, `judgedLeastOpacities`), so nothing downstream
  rebuilds the rules. `LampSlideSurfaceAgreementTests` draws each slide
  without its words and holds the pixels under every mark to what it was
  judged on, in both directions, over pictures busy, calm, half and half,
  engraved and white, and none, every backing, rules, reveals, a video,
  drift, 4:3 and right to left. It first found 133 disagreements; these
  closed them:
  - The picture is softened under every shown word, and every rule's ring,
    whatever the cover's strength: the sampler softens before it reads.
  - A rule is judged over its ring (its rect and its gap), on its cover
    and off it where a reveal may leave it either, in the best of the
    theme's accent, the frame's, the words' colour and the two grounds;
    one short of 3:1 in all of them is flagged (`ruleContrast`) and
    `render_deck` names it.
  - The credit is judged on a frame's cover where one lies under it.
  - A laid-out slide is said to be one (`laidOut`), not taken to be one
    where no colour was asked, and is judged at each band's cover and at
    its own band alone, as a reveal may draw it; its bands join a block
    needing no cover too, which had stood in the band's fade.
  - The report counts only covers drawn, warns of a `fit` on a shade (a
    plate's alone), and names the inherited ink the settle turned down.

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
- **Frames that overlap** keep their covers apart only as far as the
  frames are apart; where a frame with a backing lies over another, its
  cover can lie under that frame's words, and both validators say so. The
  agreement test knows it: those words are judged under their own cover and
  drawn on the neighbour's plate. Judging them needs two covers composited
  under one mark.
- **Left, an edge (Codex): a band's cover between a reveal's first and
  last steps.** A laid-out block is judged at its own band alone and at the
  band every part joins, the two ends of a reveal. Three blocks arriving in
  turn can join, at a middle step, into a band whose strength neither end
  takes, say 45%, and an ink that reads at both ends can fade there: a
  mid-grey such as `#757575` passes over a picture at no cover and at full,
  and falls short against a cover part way between. It takes a theme or a
  slide ink that mid-grey, a revealing laid-out slide of three or more parts
  whose needs differ, and a picture whose tone the band moves toward the
  ink's. It stays: judging every step would mean judging each subset of the
  slide's parts, the cost rises with them, and Lamp's own themes pair a
  light ink with a dark ground, where a cover only ever helps.
- **Left, an edge (Codex): a fallback ink ranked before its blocks join a
  band.** Where the asked ink is turned down, Lamp's own are ranked by each
  block's least cover, not at the strength of the band the blocks are then
  joined into. A mid-grey such as `#767676`, ranked first where a block
  needs little cover, can fall to about 1.5:1 once that block joins a 64%
  band laid for a brighter neighbour. It takes such a grey among the
  theme's inks, a laid-out slide whose blocks' needs differ enough to merge
  into a stronger band, and a picture the band pulls toward the grey. It
  stays for the reason the edge above does: Lamp's themes pair a light ink
  with a dark ground, where a stronger band only helps, and ranking at the
  joined band means solving the bands before the ink they are solved for.
- **Left, an edge (Codex): a rule inside a shade's feather.** A rule is
  judged at the shade's full strength and at no cover, but a shade fades
  past its padding, and a rule standing in that fade lies on a grey
  between the two. A mid-grey rule such as `#777777` can read at both
  ends and fall short at the feather's grey. It takes a shade (a plate's
  edge is sharp), a rule set where the fade falls, and an ink near the
  picture's tone at mid strength. It stays: the fade's strength varies
  across the rule's width, judging it means sampling the feather as drawn,
  and Lamp's themes give rules a light or saturated accent that a cover
  only darkens behind.
- **Left, an edge (Codex): the band gap on a canvas not of the deck's
  ratio.** Blocks join a band where they lie within `162/900` of the
  slide's height of each other, a fraction fixed for the deck's own
  shape. A canvas sized off that ratio draws its gap smaller than the
  join assumed, so the bands drawn can differ from those judged: blocks
  judged as one band can be drawn apart, at strengths the slide's report
  doesn't give. Studio and the presenter keep the ratio, so it takes a
  host that sizes the slide otherwise, which none does.
- **The full surface model waits** (a core surface of ordered, composited
  layers that the canvas draws as they are): until a second mark needs
  layers composited, as overlapping frames would, or the plan's item 8
  puts a picture in a frame. The narrow fixes closed every disagreement the
  agreement test found but those and a thin rule judged on coarse cells.
- **Studio's controls** for backing, rule and ink, and its lines under
  them, are record 0076's.
- **Left, two edges Codex raised in its fourth round,** each needing a
  palette or a geometry few slides have, and real work to judge:
  - Lamp's own fallback inks are ranked by each block's least cover, not at
    the one cover the frame draws. With a deck whose two grounds are white
    and a mid-grey, over a picture half black and half near-white, the grey
    can win and then read at about 1:1 under the white cover. Lamp's themes
    pair a light and a dark ground, where it doesn't arise.
  - (Closed since: a rule is judged on its cover and off it where it meets
    one, so one straddling a plate's edge is coloured for both.)
- **Not a defect, checked:** Codex's fourth round held that the Swift
  validators' `^#[0-9A-Fa-f]{6}$` accepts `"#FFFFFF\n"`, as a `$` before a
  final newline would. Foundation's regular-expression search doesn't
  match it (checked 2026-11-28), so Swift and Python agree.

## Rejected

- **A `none` backing:** the agent could then lower the cover below what the
  words need, and readability is Lamp's guarantee, not a choice.
- **An unchecked ink:** a colour that reads over one picture is lost over
  another, and the agent can't see a video's frames before they play.
- **Outline and shadow:** the measure is contrast cell by cell against what
  lies behind the words; it has no way to judge a stroke's or a shadow's
  help, so Lamp couldn't promise they read.
- **A frame-filling plate's padding laid outside its frame** (the first
  version): with 64 units of padding a solid plate reached under a
  neighbouring frame's words and hid them where both were the same colour.
- **Keeping the bands on composed slides:** they darkened the picture the
  author placed the frame to leave clear, and gave two frames one ink.

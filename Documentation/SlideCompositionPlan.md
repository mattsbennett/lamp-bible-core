# Slide composition plan

Agents may design a slide of their own: where its words go, how they are set,
and what lies under them, beyond the built-in layouts. The owner asked for it
on 2026-11-28 ("completely free to build custom layouts and design schemes,
e.g. video/image backgrounds with intelligently placed text and dynamic
contrast rules for readability"). Fable planned it in three rounds. Each item
is reviewed by Codex under the change workflow's loop
(`.claude/skills/lamp-change-workflow/SKILL.md`, step 4), and its record is
written, and numbered, as it lands: item 1's is 0058, item 2's 0071 (origin
had taken 0064 and then 0068), item 3's 0066, item 4's 0065 and item 8's
first step 0080.

## The shape

**Whatever follows the words, Lamp draws from fields: type, colour, panels,
rules and ink. Whatever doesn't depend on the words, the agent bakes into the
picture or video behind the slide.**

- **The words stay blocks** with their roles. Slide Studio keeps editing them,
  and reveals, emphasis, manuscript checks and VoiceOver work as before.
- **A composed slide still names an ordinary layout.** A phone that doesn't
  know composition draws that layout, so the agent chooses one that reads well
  plain.
- **The agent places; Lamp measures.** An agent may name a frame's ink and
  backing. Lamp checks them against what is under the words, covers the picture
  as far as reading needs, and overrules an ink that can't be read, saying so.
- **Panels, gradients, masks, textures and shapes** are pixels in the
  background still or video, made with `render_animation` or any tool and
  brought in with `prepare_video`. Lamp has no vocabulary for them.

## Facts the plan rests on (checked against the code)

- The format was closed to geometry by design: "Authors choose layouts and
  content roles while platform renderers own typography and geometry"
  (`LampPresentationDeck.swift:6-7`). The deck skill told agents not to invent
  coordinates or font sizes, and not to choose text colours or add a darkening
  layer.
- `layout`, block `kind` and `placement` are plain Codable enums. A value a
  shipped phone doesn't know fails the whole deck there, so composition is a
  new optional key, never a new layout. A `variant` decodes leniently
  (`LampPresentationVariant.swift:45-47`).
- Readability today is measured, not a plain scrim. Each block gets the least
  cover that reads, and drift is judged across moments
  (`LampPresentationBackdrop.swift:270-373`). But:
  - the cover is a band across the whole width of the slide
    (`LampPresentationSlideCanvas.swift:448-460`);
  - one ink serves the whole slide;
  - a video is judged against every grey (`LampPresentationBackdrop.swift:283-292`).
- Slide Studio's edit tracking compares whole slides
  (`PresentationStudioEditsSupport.swift:113-114`), so any new field is
  tracked once it is on the slide or theme.
- Studio's Duplicate gives every block a new id
  (`SlideStudioView.swift:1576-1587`). So blocks name their frame, rather than
  frames listing block ids.
- A schema version change makes shipped apps refuse the deck
  (`LampPresentationDeck.swift:523-529`), so the version stays.
- **Older Macs are not a concern** (owner, 2026-11-28: the only Mac user so
  far). Shipped iPhones are: they read synced decks and store their bytes
  verbatim.

## Order

1. **Frames (record 0058).**
   - Slide `composition` with named frames, and block `frame`.
   - The canvas path for a composed slide.
   - Both validators, in agreement.
   - The deck skill and the format reference rewritten, including the stale
     lines on video readability.
   - `render_deck` can draw a slide as a phone that doesn't know composition
     shows it.
   - Readability used today's bands until item 2.
2. **Readability per frame (record 0071).** Built.
   - Cover local to each frame, and an ink per frame.
   - The frame's `backing` (`auto`, `shade` or `plate`, with fit, padding,
     radius, colour, and an opacity floor) and `rule`.
   - An `ink` the agent names, used only where it reaches 4.5:1 with the cover
     Lamp adds. The result says when Lamp overruled.
   - Plain-layout slides keep their bands.
3. **Type tokens (record 0066, built).** Theme `type` by role (heading, body, citation): weight,
   case, letter spacing, line spacing, and the heading scale inside frames. A
   frame's `type` overrides it.
   - Case is for headings and citations only, never scripture, quotation or
     body: uppercase erases LORD/Lord. The `word` heading is exempt.
   - Applied where text is drawn and where it is measured, which must agree.
4. **A slide's own theme (record 0065, built).** A partial theme on the slide: colours,
   typefaces, highlights and type. Its ground stays `backgroundColor`, so a
   shipped phone keeps it.
5. **`survey_backdrop` (record 0078, built; see "Item 5 at build level").** Where a picture is busy or calm, and the cover each ink
   needs there, from the renderer's own measure. A pure function in core,
   exposed as a deck tool.
6. **A video's tones (record 0072, built).** `videoRange`, written by `render_animation`,
   `prepare_video` and Studio's Choose Video, replaces judging a video against
   every grey. Also a still-only `render_animation`.
7. **Studio (records 0076 and 0077, built; dragging frames deferred).**
   - Frame outlines on the preview.
   - A Frame menu on each block.
   - Backing, rule and ink controls; when Lamp overrules an ink, Studio says
     "Not readable here; Lamp is using …".
   - Type controls in the look pane and per frame.
   - Deck's, Inverted or Custom for a slide's theme.
   - (Remove Arrangement moved into item 1.)
   - Dragging frames is deferred until the owner has seen agent-built slides.

8. **A frame holds a picture or chart** (built 2026-11-30; see "Item 8 at
   build level"). Step 1, a still picture (record 0080), step 2, a chart
   (record 0094), step 3, a held picture that plays (0069, amended), and
   step 4, Studio's Frame menu for it (0084) and `survey_backdrop`'s echo
   of its frame (0078). A frame holds only the
   picture or chart the layout draws beside the words, so the layout and the
   arrangement still never draw different things (0058's content parity,
   from Fable's third round).
9. **What a slide plays, asked in one place (record 0069, built).** Core's
   `playback(locate:exists:)` says a slide's clip and loop; the canvas plays
   by it, and Studio places a new movie by the slide each placing would make.

Two more records go with these: one that what follows the words is drawn and
what does not is baked, and one that older-Mac rewrites aren't designed for
while there is one Mac.

## Revision after five review rounds (2026-11-28)

Codex's rounds on items 1 to 4 found no P0 or P1, but three classes came back
in every round, which the change workflow reads as a hole in the plan. Fable
replanned them; the claims below were checked against the code.

1. **Studio's movie placement (first to build; record 0069).** Studio
   re-implemented the canvas's playback rules, and each round found another
   way the two differed (clip or loop, a chart in the slot, an unplayable
   format, a clip blocking a loop, a missing file). The rules that bit are
   between blocks, so the block is the wrong unit.
   - Core: `LampPresentationSlide.playback(locate:exists:)` returns the
     slide's clip and loop as the canvas plays them, built on `playedClip`,
     which stays file-blind so reveal steps match a remote with other files.
     The canvas keeps only its gates: presenting, and Reduce Motion.
   - Studio tries its edits in order (behind, beside, in place of the
     slot's picture) and takes the first whose resulting slide draws the new
     picture, plays the new movie and stops no other.
   - Tests: a core table of what lies behind and beside, file present or
     missing, plain or arranged; the Mac crosses it with the new movie's kind.
2. **One attribution: the stored order's (owner's decision, 2026-11-28;
   record 0070, built).** A passage's citation was decided twice: by the layout from
   the stored order, which is what a shipped phone draws, and per frame by
   the composed reveal. The remote projection's reorder rules alternated
   between the two, and the phone pairs by stored order whatever the remote
   shows. Now:
   - A slide's attribution is its layout's reading of its stored blocks,
     exposed once in core. Frames place words; they don't pair them.
   - The projection is the stored order, less what the arrangement leaves
     out, with no reordering; `.blank` only where the layout would drop
     framed words.
   - The composed reveal brings a citation with the passage attribution
     gives it, whichever frame holds it.
   - Both validators warn where the frames contradict it: a citation closing
     passages from two frames, or a passage whose next citation in its frame
     isn't its own. The fix is always a reorder. The "quotations share one
     citation" warning applies to arranged slides too.
   - Tests: a property test over generated arranged slides, the same corpus
     through the validators' agreement test.
   - 0058's projection paragraph is superseded in part by 0070.
3. **Lamp draws only what it verified (narrow; record 0071).** Readability
   measured one surface and drew another, eight times over by four
   mechanisms: covers bleeding into other frames, ink judged at the least
   cover, rules and the credit judged off their own ground, a blur skipped
   where sampling blurred. Measured first, against the code as it was:
   `LampSlideSurfaceAgreementTests` draws each slide without its words and
   holds the pixels under every mark to the surface it was judged on, in
   both directions, and found 133 disagreements, nearly all one mechanism.
   So the fix was narrow, not a new model:
   - One judgement for every mark (`judge`), handed the surfaces it is
     judged on and reporting them; the treatment reports the cover its
     checks used.
   - The blur under every shown word and every rule's ring, whatever the
     cover's strength.
   - A rule judged over its ring, on its cover and off it where a reveal
     may leave it either, in the best ink there is, and flagged under 3:1.
   - The credit judged on a frame's cover lying under it.
   - A laid-out slide said to be one, and judged at its bands.
   - Built. The full surface model (a core surface of composited layers the
     canvas draws as they are) waits until a second mark needs layers
     composited, as words over an overlapping frame's plate would; item 8
     keeps every mark off a held picture, so it needs none (0080).

## Item 8 at build level (Fable, 2026-11-29)

**A frame holds the picture or chart its layout draws beside the words.**
Narrower than the first line of the plan: no new key, since every block
already decodes `frame` and only the validator refused it on a non-word.
- **The shape.** The picture or chart names its frame with `frame`, as words
  do. A frame holds only the layout's side slot, `plan.image`, with its
  caption under it; the title, closing and two-column layouts have none. A
  phone without composition ignores `frame` and draws that block beside the
  words, which is what `plan.image` is. The picture is shown whole, as a
  layout shows it.
- **The parity rule replacing 0058's:** an arrangement draws a picture or
  chart only where its stored layout draws that same block. What the layout
  draws and the arrangement doesn't is warned of, with the reason.
- **Held only where nothing can lie over it:** no words in its frame but the
  picture's caption (and unframed words never fall back into it); no other
  drawn frame meeting it, counting a rule's reach either way, twice the gap
  and the rule's weight, taken on the 1,200 grid; and, until step 3, no
  `video` or `clip` (step 3 took that away). The caption stands directly under the fitted picture. Otherwise it stays in `ignored`, as before.
- **Readability:** `judge` is untouched, since no other mark can lie over a
  held picture (frames disjoint, covers clipped to their frames, rules kept
  off by the reach, no foot credit beside a side picture, the caption
  ordinary words). The full surface model stays deferred.
- **Steps.**
  1. **A still picture in a frame (record 0080, built).** Core's plan,
     refusals and accessors; the canvas's `heldPicture(unit:)`, an
     `AnyView` for the iOS Release silgen crash, drawn in the frame with
     its caption fitted first; the agreement test's probe hiding words, not
     the picture; both validators, `render_deck`'s notes and missing files,
     Studio's sentence and the skill.
     Studio's side was revised by the planner after three review rounds
     each found a Studio edit that left a held picture undrawn: Studio's
     controls copied core's rules one at a time. Now a choice on a
     picture's row is offered only where the slide it makes loses nothing
     drawn, imports are judged the same way when they finish, and what
     isn't drawn is said from the slide in core's words (record 0084).
  2. **A chart in a frame (record 0094, built).** Held exactly as a
     picture is: the chart refusal gone, and a chart's stray `video` not
     moving. Over a picture behind the slide the drawn frame is a solid
     plate filling it (`standingAChart`), padding and radius kept, its
     colour or the theme's background; on the plain ground, no plate. The
     chart reports one text bound, its rect, so its frame always has an
     ink, judged on the plate or the ground, and is hidden when probing;
     a rule stands by the caption alone, and the slide's backdrop summary
     leaves chart frames out. Its quieter text stays quiet only where the
     ink at 0.65 keeps 3:1 (a `quiet` mark). Both validators warn of a
     backing's `form`, `fit` or `opacity` over a picture and of a frame
     under 0.36 by 0.64 of the slide. Departures from Fable's build-level
     plan:
     - The plan's step said "enables Add Chart"; Studio can't give a block
       a frame until step 4, so Add Chart applies 0084 instead, on every
       slide: offered only where the slide it makes draws the chart and
       loses nothing, tried unframed, then in each drawn frame.
     - The quiet flag covers eleven sites, not ten: the empty chart's
       placeholder text is quiet text too.
     - Built-in themes' quiet text, measured on the placeholder panel
       (Codex's first round): parchment 4.3:1, the least, harbour 4.5,
       linen 4.8, the dark themes 5.5 to 6.6.
     - After Codex's first round: the size warning counts the room inside
       the padding; the chart's warning replaces any frame's advice on
       form, fit and opacity; and an edit Studio offers keeps every words
       block where it stands (`displaced`), Add Chart's and the picture
       choices' alike.
     - After Codex's second round: the room is measured on the deck's own
       grid; a caption counts as a credit only where it credits a picture
       or chart the slide draws; each slide's plan is read once for the
       Studio checks. A rounded plate under the chart was checked and is
       not a defect (a radius is drawn at most its padding).
     - After Codex's third round: the plate's colour and ink are core's
       (decided in core), with no part for the picture, reversing round 1's
       decline; the chart's marks on it are judged on its colour alone; a
       new picture goes behind where a chart holds the place beside the
       words, else is withheld; Studio reads where each block stands in one
       pass.
     - After Codex's fourth round (Fable's ruling): a held chart over a
       picture is its frame's plain-ground look on its plate
       (`heldChartLook(in:over:)`), told by the plan, not the file; the
       picture's treatment is never asked; only a rule's ring is still
       read over the picture; both validators decide with the slide's ink
       as the canvas does.
     - After Codex's fifth round: a frame's fit says where its caption
       leaves a held chart less than a layout's room,
       and `render_deck` notes it; a rule's ring at a rounded plate corner
       is judged by the plate's shape; a backing colour Lamp can't read is
       reported overruled.
     - After Codex's sixth round: the fit says why a held chart's room is
       short (`chartRoom`), and the chart is cut at the room its caption
       leaves; a bar chart's note has its own room; a rejected backing
       colour stays rejected; a drawn caption becoming the new chart's
       counts as displaced.
     - After Codex's seventh round, ruled by Fable: the plate holds its
       frame's rule, its padding at least the rule's reach and its radius
       cut to what is left, so the rule is judged on the plate alone, and
       the validators say where that changes either; the chart's room
       comes first, its caption offered what a layout's room for a chart
       leaves (`LampHeldChartLayout`), and a frame with no caption has its
       room said; the plan says which caption it takes and draws nowhere,
       so Add Chart doesn't take an image slide's shown caption.
     - After Codex's eighth round: a blank slide's caption drawn nowhere
       is among what the plan doesn't draw; a held chart's plate is laid
       from its frame's place where all its ink is cut. The least room
       for a held chart is now title-and-body's chart slot, 0.64 of the
       slide down, not 0.5.
  3. **A held picture plays** its video or clip (0069, amended, built
     2026-11-30; no new record). What a slide plays is asked of
     `[pictureBehind, pictureBeside]` at the three places that choose it:
     `playedClip`, the loop in `playback(locate:exists:)`, and the
     validator's one video and one clip a slide (`drawnMedia`), mirrored in
     `validate_deck.py`'s `drawn_media`. So an arranged slide plays the
     picture a frame holds where it is drawn, and one no frame holds
     nowhere. The `moving` refusal is no longer produced by either
     validator. Core keeps the case and its message (Codex, round 1): the
     Mac on origin still names it, and core lands first.
     - **After Codex's first round:** both validators count as a slide's
       loops only what `playback` would loop, a picture with no clip and a
       video Lamp plays (core's `playableLoop`, which `playback` now asks
       too; Python's mirror checks the same). A picture behind with a clip
       and a video had made both say a held loop was shown still, though
       it plays. Laid-out slides had the same mismatch, and the same
       predicate fixed it there.
     - **Follow-up:** remove `Refusal.moving` once the Mac's step 3 commit
       is on origin and nothing names it. Done with the slide design layer
       plan's item 3.
     - **The canvas needed nothing.** `heldPicture(unit:)` is the layout's
       own `imageArea`, which already laid `playback(of:)` and a streamed
       clip over the still, in the picture's rounded clip; it draws a
       held picture's movie as the layout draws one beside the words.
     - **The reveal needed nothing more:** the composed `revealPlan`
       already asked `playedClip` for its play step, so a held clip that
       starts on a click plays on its own step, last, and the remote's
       projection plays it at the same moment.
     - **Readability is untouched:** no words lie over a held picture, and
       `movingTones` still reads the picture behind alone.
     - **The validator reads the two from the plans it already has**
       (`plan.background` and `composed.heldPicture`, what the accessors
       answer), inside its `drawnMedia` closure. Asked in `validate`'s own
       body, through the accessors or a helper, its Debug frame grew by 4
       to 8 KB, and the Mac's agreement test ran a test thread out of stack
       (SIGBUS, in `bothValidatorsWarnAlikeWhereFramesContradictAttribution`):
       `validate`'s frame is about 200 KB and the attribution path under it
       (`attributionIssues`, `layoutReading`, `composedPlan` at 100 KB,
       `plan`) about 300 KB, of a 512 KB cooperative thread. A closure's
       frame is its own. That margin is a standing risk for any change to
       `validate`.
     - **Studio** lost only `.moving`'s reason. `offers` now offers a held
       still a video and a clip wherever the slide each makes loses
       nothing, and `placing`, which judges by `playback`, puts a new movie
       in a held still's place as on a laid-out slide, before the picture
       behind's (it used to take the picture behind's). `attaching`'s drop
       is no longer reached by any known slide, and is kept so a rule core
       adds reaches an import.
     - **Readers of `playedClip`** (the remote's `sent`, the Mac's
       `SlidePresentationView`, iOS's `DeckViewerView` and
       `PresentationRemoteView`) ask only whether and when the slide's clip
       plays, never where it is, so they follow unchanged.
  4. **Studio's Frame menu for the side-slot block**, one undo, and
     `survey_backdrop` echoing the held frame's rect (built 2026-11-30; no
     new record, dated lines on 0084, 0078 and 0080). Item 8 is done.
     - **Studio.** `SlideStudioFrameMenu` opens past its `isFramed` gate
       to the block `SlideStudioPictureChoices.frameOffers(for:on:)`
       answers for: on an arranged slide, the layout's `plan.image` alone.
       Its choices are each drawn frame and No Frame, as checkmarked items:
       a frame offered where the slide it makes draws the block there and
       neither `lost` nor `displaced` finds anything; No Frame, which no
       arranged slide draws, only where it loses nothing, so only where the
       block isn't drawn now. A held block therefore can't be unframed from
       the menu. Withheld items are dimmed with the reason as their second
       line (after Codex's second round; it had been their help, which a
       disabled menu item never shows): core's refusal where the frame
       wouldn't hold it, else what would be hidden or moved. One
       `SlideStudioUndo.write` a choice.
     - **The survey.** Core's survey is unchanged; the tool's report gains
       `held` (the frame, the block's kind, its stored rect and a note
       saying word frames keep clear of it, a rule's reach included, with
       the reach's numbers from core's constants), read from the composed
       plan. Mirrored in the tool's description, the format reference and
       the skill.
     - **After Codex's first round:** a chart is offered a frame only where
       core's `givesAChartItsRoom` (new, the validator's size question,
       now asked there too) says the frame gives it a layout's room; a
       picture's frames are unchanged, a picture having no least room. A
       stale or blank frame name shows no choice as made, so No Frame
       clears it. The survey's reach fractions are rounded up past half a
       thousandth more (0.042 for 38/900 left a frame placed there inside
       the reach), and the heaviest rule's are given too.
     - **Add Chart is held to the room too**, so it and the Frame menu
       agree: it passes over a frame that fails `givesAChartItsRoom`, on
       the deck's ratio, which both its call sites in `SlideStudioView` now
       pass, and where every frame that would draw the chart is too small,
       it is withheld with the menu's room sentence.
     - **After Codex's second round:** every withheld menu item in Studio
       (Add Content's Chart and Picture, Add Video's three, the Frame menu)
       says why as its subtitle, not only its tooltip; the survey's note
       says no other frame, an empty one included, may overlap the held
       frame, with the rule's reach apart; `givesAChartItsRoom` allows the
       canvas's `chartRoomSlack`. Declined, as left in 0084: a picture
       offered a frame its caption leaves no room in.
     - **After Codex's third round:** a chart's caption following it into
       a frame counts in the frame's room: Studio measures one line of it
       at its smallest with the canvas's own means and gap
       (`LampHeldChartCaption`, in LampPresentationUI) and withholds a frame
       that leaves the chart less than a layout's room past it. The
       validator stays on frame size, `render_deck`'s fit report catching
       a captioned frame that is short (0094). A frame value that isn't a
       name counts as stored, so No Frame clears it. The planned "constants
       the layout uses" held for the gap and the smallest size; a line's
       height has no constant, being the face's, so it is measured.
     - **After the rebase onto the Studio fixes:** Add Chart's one search
       keeps the room check after its hide and move checks, reading each
       probe's plan once (`chartCrowded` takes the probe's `Reading`). A
       test run deadlocked on the first `NSFont` set up off the main
       thread beside a SwiftUI render on it; `LampHeldChartCaption` and
       the Studio functions that reach it are `@MainActor`, and so is the
       choices' test suite.
     - **After Codex's fourth round:** the Frame menu probes its frames
       only as it opens (`SlideStudioHoldingMenuContent`; 0.17 s to 0.002 s
       an edit on a 252-frame slide, Debug); a caption's line is measured
       whatever its breaks; Add Chart lets a hide or move fault come first
       only for a frame big enough for a chart, and names a frame whose only
       fault is its room before one too small that would also move words.
     - **Departure from the brief:** the brief asked that every offered
       choice give a slide that draws the block. No Frame never does on an
       arranged slide, so it is held to 0084's rule instead (loses nothing
       drawn) and is offered as the current choice or for a block not
       drawn now, such as one naming a frame that overlaps another.
- **Rejected:** baking the side picture into the background (the phone
  lays the layout's words over it, and a chart can't be baked); a new key
  or placement value; words over a held picture (needs the surface model);
  holding what the layout doesn't draw; more than one held picture.
- **Known edges:** a caption that fills the frame leaves the picture no
  room; the reach is conservative at 16:9.

## Item 5 at build level (Fable, 2026-11-29)

**`survey_backdrop`: where an ink needs no cover, from the renderer's own
measure.** Cut back from the first line of the plan: no busyness number (the
renderer has none, so one would be a second measure), no grid per form (a
form's cover follows from the need through `drawnCover`), no candidate rects
(`render_deck` already reports a placed frame).
- **A bound, not the 95% measure.** `treatment` forgives 5% of a region
  (`coverage`), and words fill only part of a frame, so a rect clear at 95%
  can hold a word rect that isn't. The survey takes each cell's worst
  sampler cell, so clear in the survey is clear for any words inside.
- **Core:** `LampPresentationBackdrop.survey(theme:moments:tones:)`. A grid of
  `columns/10` by 9 (16 by 9 widescreen, 12 by 9 at 4:3), each cell 10 by 10
  sampler cells; for each of the theme's two ink and scrim pairs, the greatest
  `leastScrim` over its sampler cells at every moment and over the tones, and
  up to three largest all-zero rects, `clear`. The two pairs are extracted
  from `treatment` into one static both use.
- **The renderer's own:** `LampPresentationSlideCanvas.survey()` builds the
  canvas undrawn and passes its own look, reading theme, drift and tones
  through the backdrop cache, so focus, tint, a slide's theme and
  `videoRange` can't differ from a render.
- **Tool `survey_backdrop`** (read-only): `deck` and `slide`; returns the
  picture, grid, what moves, and per ink its `cover` and `clear`, with a note.
  An agent places frames inside an ink's `clear`, then confirms with
  `render_deck`; outside it, the frame's cells' greatest cover is the most an
  `auto` backing will need.
- **Tests:** a frame in a surveyed `clear` rect draws no cover (core
  property and a render through the 0071 agreement test); a mid-grey picture
  has nothing clear; the tool changes exactly as the canvas's backdrop does;
  the tool names no sampler; a narrower range never raises a cover;
  treatments are unchanged by the extraction.
- Its own record, 0078. Built after item 6's second half, whose tones it takes.

## Items 6 and 7 at build level (Fable, 2026-11-28)

**Item 6, a video's tones (record 0072; built).** `videoRange: {"low", "high",
"bytes"}` on a picture block: the grey levels its loop or file clip shows,
and the size of the file measured. Core judges the still plus the greys in
the range, falling back to every grey, as today, where the range is absent
or unreadable, the clip is streamed, or `bytes` doesn't match the file.
- Before item 3's readability fix lands: the lenient model and
  `LampPresentationBlock.movingTones` (`nil`, `.any`, `.range`); one Mac
  measure that runs each frame through `LampPresentationBackdropSampler`,
  widened a grey step; `render_animation`, `prepare_video` and Studio's
  Choose Video writing it, Remove Video clearing it; both validators' checks
  (order, 0 to 1, a block that plays no file, stale `bytes`); and a
  still-only `render_animation` (`still: true`, `at`).
- After it: `treatment` takes tones in place of `overAnything`, `everyGrey`
  becomes `greys(in:)` through the tint, the cache key carries the range,
  the four `video != nil || clip != nil` copies become `movingTones`, and a
  video row joins the agreement matrix.
- The range is the whole picture's, so a video with black and white anywhere
  gains nothing; the record says so.

**Item 7, Studio.** First a core step, once item 3's report settles:
`LampPresentationFrameTreatment.verdicts` (ink replaced, inherited ink
replaced, backing replaced, short, rule short), which `render_deck`'s notes
and Studio both format; the canvas's report as a SwiftUI preference; and
`composedPlan.home(of:)`, `frame.unitRect`, the theme's frame colour names
and `slide.themeChoice(over:)`. Then two pieces, each its own file:
- **Frames** (`SlideStudioFrames.swift`): outlines on the preview, a Frame
  menu per block, backing, rule and ink controls, and "Not readable here;
  Lamp is using …" from `verdicts`.
- **Look** (`SlideStudioLook.swift`): type controls by role, and Deck's,
  Inverted or Custom for a slide's theme.
- No Studio file calls `contrast(`, `treatment(` or `plainLook(`, and a
  source test holds it. Dragging frames stays deferred.

## Item 1 in detail

```json
"composition": { "frames": [
  { "name": "verse", "x": 0.06, "y": 0.56, "width": 0.42, "height": 0.36,
    "align": "leading", "anchor": "top", "size": 48 } ] }
```

- **Geometry.** Fractions of the slide from its top left, as `focus` is, so one
  composition serves 16:9 and 4:3. A frame must lie on the slide.
- **`align` and `anchor`.** `align` is `leading`, `center` or `trailing`;
  `anchor` is `top`, `middle` or `bottom`. An unknown value draws the default
  (`leading`, `top`) and is warned of.
- **`size`.** The frame's prose size in design units (14 to 160, default 48).
  The frame steps its type down until its words fit. A title is set at 1.6
  times the step, which item 3 makes the theme's `scale`; a citation follows
  its passage as everywhere else.
- **Which blocks go where.**
  - A block names its frame with `frame`.
  - A text block that names no frame, or one the slide doesn't draw, joins the
    frame of the block before it, else the first.
  - A caption with no frame, under a picture behind the slide, stays that
    picture's credit at the foot.
- **What a composed slide draws.** Words in frames and one picture behind
  them. A chart or a picture beside the words is not drawn, and is warned of. A
  figure is drawn as its lines.
- **Revealed** frame by frame in the order the frames are listed, passage by
  passage and list item by list item, with headings there from the start.
- **No usable frame** means the slide is drawn by its layout.
- **Decoding is lenient,** so a later addition can't stop this build opening a
  deck: an unknown key is ignored, and a malformed value reads as absent.

**Tests that must bite**
- A deck using every new key decodes through a frozen copy of today's shapes
  (the shipped phone's).
- With the new keys deleted, it validates with no errors or "does not draw"
  warnings.
- Duplicating a composed slide, with every block id regenerated, draws the
  same frames.
- Words stay inside their frame at both ratios, and a body twice too long steps
  down.
- An unnamed block joins the frame before it.
- Both validators warn at the same places.

## Rejected

- **A `custom` layout:** every shipped app fails to open the deck.
- **The agent baking whole slides, words included:** it already exists, as a
  blank slide over a baked picture. Studio can't edit those words, and nothing
  reveals, lights or is checked.
- **The renderer placing words in a picture's calm region by itself:** a stored
  arrangement can be seen, edited and reviewed. A video can't be read before it
  plays, and two devices could disagree.
- **An open-ended design vocabulary** (gradients, masks, textures, shapes,
  blend modes): it would be endless in Studio and in both validators, and it
  bakes perfectly well.
- **Frames listing block ids:** Duplicate renews every id.

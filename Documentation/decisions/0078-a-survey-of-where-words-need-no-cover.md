# 0078. A survey of where words need no cover

Status: Accepted, 2026-11-29. Built (core: `LampPresentationBackdrop.survey`
and `inkPairs`, `LampPresentationSlideCanvas.survey()`, held by
`LampPresentationBackdropSurveyTests`,
`LampPresentationBackdropSurveyCanvasTests` and
`LampSlideSurfaceAgreementTests`; `lamp-bible-macos`: `survey_backdrop`,
`LampDeckTools.surveyBackdrop`, held by `DeckToolTests`). Amended
2026-12-01, record 0111: the survey solves the least wash (**What
follows**, "The least wash").

## Context

An agent composing a slide over a picture placed its frames by eye and
learned from `render_deck` how much cover Lamp then drew. Lamp already knows,
before anything is placed, how much cover words in each of the theme's two
inks need over each part of the picture; nothing told the agent.

## Decision

**`survey_backdrop` reports, for a slide's picture behind, where each ink's
words need no cover, from the renderer's own measure.**

- **A bound, not the 95% measure.** `treatment` forgives `coverage` of what
  lies behind a block, and words fill only part of a frame, so a rect that
  reads over 95% can hold words that don't. Each survey cell takes the
  greatest `leastScrim` of its sampler cells, each alone. So words anywhere
  inside cells surveyed at 0 need no cover: `clear` is exact. Outside it the
  cover is a guide, not a bound, which `render_deck` confirms: one cover
  laid across several cells can need more than any of them alone, where it
  brings a light cell too near an ink between the grounds (a `#757575` ink
  under a white scrim needs 0.99 across cells that each say 0.45).
- **The grid.** `columns/10` by `rows/10` of the sampler's cells: 16 by 9
  widescreen, 12 by 9 at 4:3, each cell 10 by 10 sampler cells. For each of
  the theme's two ink and scrim pairs (`inkPairs`, which `treatment` chooses
  between too): `cover`, a row at a time, and `clear`, up to three of the
  largest rects of cells at 0, none overlapping, as fractions of the slide
  rounded inward to a ten-thousandth.
- **Every moment and tone.** For a drifting picture, each cell takes the
  worst of what lies under it at every step of the drift; for a video, the
  worst of the greys it may show, each alone (`greys(in:)`): every grey
  where nothing is known of it or a tint sets its range aside, its range
  where its file is the one measured (record 0072). A range holds only with
  nothing laid over the picture, so every cell that needs cover, for the
  poster or for the video, takes every grey's cover too, as `treatment`
  does. Each ink says which it used (`moving`), and the tool reports it.
- **The renderer's own reading.** `LampPresentationSlideCanvas.survey()`
  builds the canvas without drawing it and reads the picture through its
  own `backdropLook` (focus, tint, theme), its `sampled` drift views, its
  `readingTheme` and the `movingTones` it judges by, through
  `LampPresentationAssetImageCache.backdrop`. The tool calls only that, so a
  survey can't read a picture differently from a render.
- **The tool.** Read-only; it takes `deck`, the complete JSON, and `slide`,
  its number, and brings the files the deck names from the workspace as
  `render_deck` does, but only the slide's picture behind and the file it
  plays. It returns `picture`, `columns`, `rows`, `moving`,
  `inks` (`ink`, `scrim`, `cover`, `clear`) and a `note`, and refuses a slide
  with no picture behind it, or whose picture's file isn't there.
- **The deck's two inks.** The survey reports the deck theme's two inks,
  the pair Lamp chooses between (`readingTheme`). A slide's own
  `foregroundColor` is not surveyed: it is offered over those two, never in
  place of one (record 0065), and is judged at render, as `render_deck`
  reports.
- **The skill.** Put the picture behind, survey, write frames inside one
  ink's `clear` in that ink, and confirm with `render_deck`.

## What follows

- A frame inside a clear rect reports a cover of 0, and what is drawn under
  its words is what was judged (the agreement test of record 0071).
- **The frame holding the picture beside the words is echoed**
  (2026-11-30, the composition plan's item 8, step 4). Where a frame holds
  the picture or chart the slide's layout draws beside the words (0080,
  0094), the report's `held` gives that frame's name, the block's kind, its
  stored rect and a note: no other frame may overlap it, whatever `clear`
  says there, an empty one included, and a frame with a rule and words
  keeps farther off by the rule's reach, else Lamp stops holding it. (The
  note first spoke of frames of words alone, but any drawn frame over the
  rect unholds it, as 0080 says; Codex's second round.) Read from the slide's composed plan
  (`LampDeckTools.heldFrame(on:)`, held by `DeckToolTests`); the survey
  itself is unchanged. The reach is said as fractions of the slide, at the
  default rule and the heaviest, each rounded up to the thousandth past at
  least half a thousandth more (`clearance`), so a frame placed at it keeps
  the hold: 38 of 900 rows had printed as 0.042, short of 0.0422 by more
  than a frame's tolerance (Codex's first round on it).
- **The least wash** (amended 2026-12-01, record 0111). The survey reads a
  washed picture as the canvas does, and reports `wash`: `now`, the slide's
  wash; `least`, the least wash, in hundredths, at which every `auto` frame
  without a floor draws no cover in its asked ink or the theme's
  foreground, not in the ink Lamp flips to (on a slide its layout draws,
  its words likewise); and `stillCovered`, each frame still drawing a cover
  at that wash, a shade, a plate or a floor among them, which no wash
  lifts. Passing need not rise with the wash, and two frames can pass
  together in a window two hundredths wide (Codex's first and second
  rounds), so it is judged at every hundredth: the slide is drawn once,
  reporting what each frame's words are judged with, the core judge is
  asked over the picture washed at each hundredth, only the cells under
  the words washed, and the least that passes is drawn again to confirm,
  with three more tries before none. A drawing that couldn't judge the
  words, the first or a confirmation, makes the answer `unreadable`
  (Codex's third round); a slide with nothing a wash could clear passes
  every wash without a scan. A slide its layout draws reports its words'
  cover as `-` in `stillCovered`. A picture replaced at its place between
  the scan and its confirmation is solved once more from the start, and
  replaced again, `unreadable` (Codex's fourth round).
  The report gives `windows`, each run of passing washes, flagged `narrow`
  under 0.05, since a phone judges for itself; `result`, `found`, `none` or
  `unreadable` (a frame a wash could clear not judged over the picture,
  whose wash is then left alone); and `renders`. An ink a frame names that
  Lamp can't read names nothing, so its words must be in the slide's or the
  deck's own. The survey brings every file its slide names, since the slide
  is drawn whole. `least` is written as null where none is found. `render_deck`'s note on a heavy
  cover names the solve. The survey's `moving` says a washed video's range
  as it washes (`washedGreys`).
- A survey is coarser than the treatment: a cell with one bright speck
  needs cover in the survey where the treatment would forgive it. Outside
  `clear`, the surveyed cover is a guide to what an `auto` backing needs,
  and `render_deck` says what it draws.

## Rejected

- **A busyness number.** The renderer has none, so one would be a second
  measure that could disagree with what Lamp draws.
- **A grid per backing form.** A form's cover follows from the need through
  `drawnCover`, so one need per ink says it.
- **Candidate frame rects.** `render_deck` already reports a placed frame.
- **The 95% measure per cell.** It forgives what words in part of a cell may
  sit on, so clear would not mean clear.

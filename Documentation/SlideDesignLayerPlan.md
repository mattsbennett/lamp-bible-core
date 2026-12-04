# Slide design layer plan

The owner's deck "Why Are There So Many Bible Versions?" (library deck
3583373A) is the quality Lamp should make easy to reach. Claude Code and
Antigravity built it on 2026-11-29 under the owner's steering, and on
2026-11-29/30 the owner asked for:

- "Lamp's implementation was too restrictive in some areas that I think we
  need to loosen/improve";
- the deck to be treated as golden output, so ordinary users can reach its
  visual design and typography;
- "the design colors i landed on are not as important - that part should be
  dynamic, though it's fine to use them for one theme";
- "I also love the custom drawn backgrounds".

62 of the deck's 91 slides sit on HTML canvas pages, rendered to stills, with
Lamp's native frames placed over them by hand. What that cost the agents was
the hand-alignment, the readability panels ("scrims") and the type limits.
Native text cost them nothing.

Fable planned this pass on 2026-11-30. The owner first chose fully HTML-native
slides, with words in HTML components drawn by WebKit. Fable argued against
that words half, and the owner then chose **"Design layer, gate words"**.

The records are numbered as each item lands, from 0096 onwards: check origin's
`decisions/` first. Each item goes through the change workflow's review loop
(`.claude/skills/lamp-change-workflow/SKILL.md`).

## The shape

**An HTML design layer drawn from a Lamp kit, with native words.**

- **The kit.**
  - Lamp's own, served at `/lamp/kit/` from a manifest, as three.js is
    (`LampAnimationRenderer`, record 0027).
  - CSS first: card, band, grid, table, steps, timeline, rule and quote mark.
    JavaScript only for the lit ground (glow, vignette, grain) and for picture
    tone (duotone, ghost, wash).
  - Lamp injects the theme as tokens at document start: `--lamp-ground`,
    `--lamp-ink`, `--lamp-accent`, `--lamp-highlight-<name>`,
    `--lamp-face-body`, `--lamp-face-heading` and `--lamp-unit`, with
    `window.lampSettings` beside them.
  - Derived colours (surface, hairline, quiet ink) are `color-mix` of those
    tokens, so a theme change re-colours the page.
- **What Lamp reads from the page**, through its own injected script, never
  the page's:
  - `data-lamp-frame="name"` gives a frame's rect, with optional `-align`,
    `-anchor`, `-size` and `-takes`;
  - a `<script type="application/lamp-settings+json">` schema (toggle, count,
    amount, choice, picture) gives Studio its controls.
- **The deck.** A lenient slide key:
  `design: { page, settings, still, drawn: { with: <fingerprint>, frames } }`.
  - The page's geometry is written into `composition.frames`, so every device
    draws without the page.
  - Core draws `design.still` as the picture behind the slide, with no
    softening blur, since the blur smeared the agents' baked rules.
  - The sampler, judge, survey, thumbnails, presenter and PDF all follow
    unchanged.
- **Words stay blocks.** Scripture, quotation, citation, reveal, notes,
  attribution and VoiceOver keep reading `slide.blocks`.
- **Readability.**
  - The native judge on each device stays the guarantee.
  - "Darken before flipping the ink" becomes a stored whole-picture `wash`
    toward the theme's ground. It is a new lenient key, not a `tint` value,
    because `tint` is a strict enum and a new case would fail decks on shipped
    phones.
  - `survey_backdrop` solves the least wash at which no frame needs cover.
- **Studio.**
  - Controls are built from the settings schema, and the page is re-rendered
    on a change of setting or theme.
  - Undo comes free, since history is the whole deck.
  - A template gallery offers the golden deck's nine slide types.
  - Studio asks the page's report for geometry and never works it out itself.
- **Phones.**
  - New phones draw the still plus native frames, with no protocol change.
  - Shipped iPhones (1.2.1, which knows no composition) draw the plain layout.
    Where a design has no frames, the still is also written as an ordinary
    background block.
- **Tools.** `render_design` generalises `renderStill` and returns the still,
  the frames and the settings schema. `render_deck` and PDF export are
  unchanged.
- **Sync.**
  - `referencedAssetNames` and `importAssets` gain the design files in the same
    commit that first writes them.
  - Page sources become a source asset class that phones don't fetch.
  - Asset names are fingerprinted, since the assets folder is flat and shared.
- **Sandbox.**
  - Pages render only on a Mac, at build or edit time: never while presenting,
    never on a phone.
  - Since page sources now sync, a CSP header comes from the scheme handler,
    and a record replaces the renderer's "not a wall" stance.
  - Open: whether a deck this Mac didn't build should re-render only on an
    explicit action.

## Rejected

- **Words in HTML components drawn by WebKit, as the end state.** This was
  the owner's first choice. It was a gated trial (item 11), which the owner
  closed as decided on 2026-12-03 without running it (0141). Against it:
  - Every check reads `slide.blocks`, so it would need an HTML parser in core
    and in the Python mirror, or a second source of truth. That is the
    "decided twice" class that records 0069, 0070 and 0084 removed.
  - It would run agent HTML on phones while presenting, though "nothing of the
    agent's runs while a deck is presented" (`LampAnimationRenderer.swift`).
  - The readability guarantee would weaken from "judged per device" to "judged
    once on the Mac's render".
  - It needs a second word renderer, while LampPresentationUI's must stay for
    phones that lag.
- **WebKit live on every device**, for the same reasons.
- **Native design primitives**, such as panels and bands as frame fields. The
  owner asked to keep drawn backgrounds, and the composition plan already
  rejected an open-ended vocabulary.
- **Shipping the agents' `vespers.js` as it is.** It hard-codes about 30
  colours; the token kit replaces it.
- **Lamp darkening automatically at draw time.** A stored `wash` can be seen
  and reviewed, and no two devices can disagree about it.

## Cheap loosenings, ranked

1. **Rewrite the skill's guidance** (`SKILL.md`'s "do not darken"): survey
   first, darken or duotone the picture, sizes for a room, rules for copy.
2. **MCP deck tools take a file path**, confined to the workspace and refusing
   links.
3. **`render_deck` names `survey_backdrop`** where a frame needs heavy cover.
4. **A label role** with small caps and tracking, and **the title scale cap
   raised to about 3.5**. Both must apply wherever text is drawn and wherever
   it is measured (0066).
5. **Comparison marks for column 1**, opt-in.
6. **A quieter overlap warning:** in the validator only for shade, plate or a
   floor.
7. **The CLI reads bundled translations**, keeping the agent access policy.
8. **An opt-in `plain` check.** Deferred until item 9: it is the only guard
   for shipped iPhones until the design layer lands.
9. **3:1 contrast for large type.** Dropped after item 5's re-count: once
   washed, no frame of the golden deck still needs cover, and the five that
   need most wash fall short of 3:1 at half of it too.
10. **A feathered frame clip.** Not cheap, because the hard clip holds 0071.
    Ship only a "cover is cut" note; item 5's re-count left it a note.

## Order

0. Push item 8's step 4 (done: core 77491f0, Mac f6d6d86b).
1. **Split the deck validator** (done: core 82250eb, 7cc9d8d, 11cae71;
   record 0100).
   - The validator moved out of `LampPresentationDeck.swift` verbatim, into
     `LampPresentationDeckValidator.swift`.
   - `validate` is a short driver over `deckIssues`, `slideIssues`,
     `slideContentIssues` and `blockIssues`, each `@inline(never)`,
     appending to one `inout` list in the old order. The driver asks the
     deepest calls itself (the composed plan, the reading, the reveal and
     the attribution) and hands their answers down.
   - Tests:
     - a pin fixture holding the full ordered issue list, landed before the
       split;
     - a stack budget: `validate` on a 512 KB thread with the worst slide
       measured, held under 405 KB.
   - Measured on that slide, Debug: 502,728 bytes before, 331,368 after.
     Release: 190,688 before (186 KiB of 512, so the hazard was mainly
     Debug's: tests and development builds), 140,000 after.
   - This plan first named a 160 KB budget. It isn't reachable by splitting
     `validate`: the attribution path alone is 308 KB, in helpers and
     shared getters the split moves unchanged. That target is item 1b.
2. Loosenings 1 to 3 (done: Mac 48300f83, 693e119e, e13b045d; record 0102).
   - The skill surveys first, darkens or tones the picture itself, and
     carries the golden deck's design rules and a contact-sheet review;
     the MCP deck prompt and `deck-format.md` say the same.
   - The deck tools take `path`, a deck file read from inside the
     workspace only (record 0102).
   - `render_deck`'s heavy-cover note names `survey_backdrop`.
3. Loosenings 4 to 6 (done: core e843b9e, 05e939a, aa76500, 8bd838b; Mac c717f698, caf90a55, 803c1f57; records 0104, 0105, 0106).
4. Loosening 7 (done: Mac 6425c270; record 0110). The deck commands, and
   the app's own import, now read the bundled translations; the commands
   read them under the agent access policy.

**1b. The shared plan getters asked once and handed down** (done: core
commits after 4cd89207; record 0145, amending 0100's budget). Planned as
shrinking their Debug frames toward 160 KB; measured, the depth was
nesting, `composedPlan` built up to nine times under one `validate`.
- Each public getter is a wrapper over an internal variant handed what it
  needs (`composedPlan(over:)`, `layoutReading(composed:)`,
  `laidOutAttribution(plan:)`, `revealPlan(plan:composed:attribution:)`,
  `playedClip(behind:beside:)`); the validator's driver asks each plan
  once and hands it to its checks.
- `validate` reaches 234,288 bytes in Debug, 245,736 as a process's first
  call, from 348,952 (331,368 at 0100); the stack test's budget is
  286 KB, 1.25 times the warmed figure.
- A plan pin, written first, holds what seven getters answer over every
  layout and form, laid out and arranged.
- Splitting `plan` by layout and hoisting `place` weren't needed for half
  the thread, and are left for a budget that needs them.

5. **The wash, and its solve in the survey** (core: record 0111, amending
   0072 and 0078). Then re-count the golden deck's frames that still need
   cover, and decide loosenings 9 and 10 from that.
   - `wash`, 0 to 1, on the picture behind: the deck theme's ground mixed
     in sRGB over the whole picture, after its tint and under any cover.
     Lenient, read only on a background image (`drawnWash`); both
     validators warn of one Lamp can't use (`washIssue`).
   - Drawn once, in the canvas's `washed(_:)` inside `focusedFill`, one
     compositing group; judged once, the cached reading's cells washed in
     `LampPresentationAssetImageCache.backdrop`, the treatment key carrying
     the wash.
   - A ranged video under a wash keeps its range, bounded below by
     washed black plus the least channel slope (chord or slope at black)
     times the range's bottom, and above by its top washed toward the
     ground's lightest channel's grey, capped at white washed.
   - `survey_backdrop` solves the least wash by halving over renders;
     Studio has a Wash slider beside Tint and a Least button (Mac d2d61d57,
     c621ddd0, a404494d).
   - **The re-count** (Mac 4f56b0de, `GoldenDeckWashRecountTests`, run on
     2026-12-01 against a copy of the library deck): of the `auto` frames
     without a floor on slides with a picture behind, those drawing a cover
     or Lamp's other ink.
     - As stored: 1 (slide 50, frame `s`). At each slide's solved least: 0;
       slide 50 asks 0.01, every other slide 0.
     - With the original loop (`window-loop-283e7040.mp4`, measured afresh
       at 0 to 1) in place of the darkened one on slides 1, 30, 81 and 89:
       6 as stored: five on those four slides, and slide 50's. At the
       solved least: 0, each of the four at 0.63, every grey's figure, as
       the loop spans black to white.
     - Above a wash of about 0.5, five frames (slide 1's `heading` and
       `verse`, 30's `q`, 81's `v`, 89's `t`), each clearing alone at
       0.63, judged at every hundredth. At a wash of 0.5 each keeps 2.98:1
       over its frame, set by the loop's washed range: short of 3:1 too, so
       3:1 for large type would not spare them that wash either.
   - **Ruling on loosenings 9 and 10:** no frame is left needing cover once
     washed, so loosening 9 is dropped and 10 stays a note. The five loop
     frames, and whether a 0.63 wash of the original loop looks as well in
     a room as the agents' darkened file, are for the projector test.
6. **`render_design`** (done: Mac f41e925d, 1ff12d93, 74303caf, b1c9b052,
   22e876af, and 31b19e2d, cf2f6021, 14607e30, be779e99, 59f9fdd1 and
   a3d4419e for Codex's six rounds; records 0114, 0115). Mac only, no
   format change.
   - `LampDesignRenderer` serves a page from `Assets` with the theme as
     tokens, reads its frames and settings schema with Lamp's script in a
     world of its own, and fingerprints its inputs; `DesignGateTests` hold
     the gates. The pages it and `render_animation` draw are walled in
     (0114).
   - **Changed after Codex's second round (Fable's ruling):** each drawing
     has a web view and a server of its own, torn down however it ends. The
     session keeps only Lamp's own data: the compiled content rules, three's
     manifest, the three.js files it has checked against that manifest, and
     the scripts' sources. Nothing a page names outlives its drawing. The kept web view first planned leaked one drawing
     into the next: its address and history grew, timers outlived their
     drawing, and late errors landed on the next. CSS motion a page keeps
     past Lamp's rule is cancelled before the frames are read, and the
     frames are read again after the snapshot, so a page whose frames
     differ between the two reads is refused; a motion during the capture
     that is undone before the second read passes. A frame may be moved but
     never turned, flipped, resized, split across boxes or under a clip, by
     a closed rule (0115), and is kept only where core would draw it.
   - `render_design`, a workspace session's tool, and `lamp-mcp
     --render-design`, through one function, draw a page in a deck's
     slide's theme, or a theme given, write only the still beside it, and
     return the frames as a composition to paste (0115). The skill, the
     deck format and the MCP prompt draw a slide's structure with it.
   - G1, on the owner's Mac on 2026-12-01, in Debug with `-O` (the Mac's
     tests don't build in Release), the machine quiet: the golden deck's 51
     pages and three fixtures at 1920 × 1080, one cold draw each and then
     20 back to back, each in a web view of its own. The slowest page's p90
     is 120 ms (`v-ms-hebrew`), inside the 150 ms target, and the median
     page takes 83 ms. A cold draw takes 85 ms, and 301 ms for a process's
     first. Loading takes most (38 ms median), then the page's draw
     (16 ms), the snapshot at the screen's scale (12.5 ms) and its redraw
     to sRGB (12 ms); making the web view costs 2.6 ms. Measured first
     with one web view kept between drawings, the slowest p90 was 145 ms,
     and warm draws were no faster than cold ones.
   - G2 passes on the three fixtures (cards, a banded table, a lit ground),
     each in two themes and both aspects: words in every reported frame lie
     on its surface and none overflows. Only the table is checked against
     its drawn pixels, and only at its header band.
   - G3 passes: the fingerprint changes with each input and with each file
     served; five draws of each fixture, fresh and kept, agree to 1/255 a
     cell, in the Vespers theme at widescreen only; and a flat ground is
     within 2/255 in four themes.
   - Neither says anything of the golden deck's pages, which mark no
     frames, nor of the kit's templates, which item 7 tests.
   - G1 is in the target tier, so item 10 plans to re-render without a
     debounce, provisionally: G1 sums the renderer's stages, leaving out the
     file checks before them and the web view's teardown after, and isn't a
     whole Studio edit. Item 10 times a whole edit before the call is
     final.
7. **Kit v1** (done: Mac 8725dfd1, 55bab727, d81f94b4, 3049db5e, 9b429d44,
   51c92748; records 0119 to 0124): the tokens, the nine templates, and
   "Vespers Candlelight" as one built-in theme. Each template is tested in
   each theme: frames inside their surfaces, and no cover needed.
   - **What was measured.**
     - `eachTemplateInEachTheme` draws 166 slides: the nine templates in all
       seven built-in themes at both shapes, at their defaults (126), and in
       Vespers each count at its least and most and each toggle the other
       way (40), with the golden deck's faces and type and words in every
       frame. Every frame is judged, its words lie within its own box and
       within what the template drew for it (G2: a card, a table cell, a
       step's column, read by its `data-lamp-surface` mark, and a timeline's
       dot under its date and words), none overflows, and none needs a
       cover at no wash; a card moved off its frames fails. That a mark is
       where its paint is is confirmed by pixel edges only for a sample:
       one drawing each of cards, table, steps and timeline at their
       defaults, in Vespers, widescreen, on a flat ground without grain
       (each card's sides, the table's head band and a banded row's outer
       sides, each step's hairline, each dot's middle; 0124 lists them).
       Section, statement, number, word study and quote draw no surface
       under their frames.
     - That "no cover" is on the softened path: each still is laid in as an
       ordinary background block, blurred slightly before it is judged.
     - The shade rule needed no tuning. One template rule did: under the
       default light, over the top left, Linen's accent number in `number`
       needed a cover of 0.29 at widescreen, so that template puts its light
       over its marks, at (0.92, −0.15). With the shade turned toward the
       ink instead, the number needs a cover in Harbour and Linen. Steps'
       accent numbers pass under the default light.
     - The first run failed only the zigzag timeline's dates above the line:
       their frame ended on half a design unit, and Lamp sets words on
       whole units. The frame now ends on a whole unit.
     - Run times, on minitail under the build lock with other builds
       running, so not a measure of this Mac: the template suite about 75 s
       a run (1,482 s for 20 in a row), the kit's 15 tests about 30 s.
     - Every new test was run 20 times in a row, and broken on purpose to
       see it fail: 41 mutants across the six commits, each caught but one
       card gap inside the grid's 0.005 tolerance, whose wider twin was.
   - **Added beside the plan.** `theLitGroundIsLitFromTheTokens` (each
     grainless pixel computed in Swift from the theme, which caught the
     glow's and the vignette's colour swapped); the colour lint reads a
     script's strings, since `lampKit.color` is the API's own name;
     `lampKit.frame` takes the kit's classes and keeps their padding; a
     table's cells are `.lamp-cell` wherever placed.
   Fable's build plan, 2026-12-01, with its claims checked against the code:
   - **Corrections to the plan above.**
     - "Vespers Candlelight" is core's existing `vespers` theme
       (#241318 / #F7EEE9 / #E39B5C, the golden deck's theme id) under the
       kit's lit ground at its defaults. The kit has no palette of its own,
       and no new built-in theme is added.
     - The golden type needs a frame's `type.scale`, `ink` and `rule`, not
       only `align`, `anchor`, `size` and `takes`. A section title is 56 at
       scale 2.5, not 140. Core's frame already has all three, so the deck
       format doesn't change.
     - The lit base #211117 is not the ground: the kit draws from the
       ground token.
     - Two grids: steps and columns at x 0.07 / 0.375 / 0.68, 0.25 wide;
       comparison cards at 0.073 / 0.373 / 0.673, 0.254 wide, heads at
       y 0.256, bodies at 0.375.
   - **Where it lives.** `Resources/AnimationRuntime/kit/` beside `three/`,
     with a `MANIFEST.json` of the same shape, which the package and both
     Xcode copy phases already ship. Design pages only: `/lamp/kit/…` is
     answered before `Assets`, and each kit file served is fingerprinted by
     its bytes' hash.
   - **Its surface.** Classes and scripts, never custom elements, since a
     shadow root would hide frames from Lamp's reader.
     - `kit.css`: `.lamp-slide`, the exempt full-slide wrapper; derived
       colours by `color-mix`; and the card, band, grid, table, steps,
       timeline, rule and quote-mark classes.
     - `kit.js`: `window.lampKit`, with `color`, `ground`, `tone`, `frame`
       and `template`.
     - One `templates/<name>.js` per template, holding its schema, markup
       and geometry.
   - **Frames say more** (amends 0115): `data-lamp-frame-scale` (1–3.5),
     `-ink` (`foreground`, `accent` or a highlight's name, never hex) and
     `-rule`, carried into `use.composition`.
   - **The nine templates:** `section`, `statement`, `number`, `word-study`,
     `quote`, `cards`, `table`, `steps` and `timeline`, with the golden
     deck's frame names. Each also takes `ground` (lit or flat), `glow` and
     `grain`.
   - **Lit ground and tone are canvas**, with grain from the kit's own seed,
     drawn at the slide's pixels. Shade moves away from the ink, by rule,
     never per theme.
   - **Custom backgrounds:** an agent's canvas page takes colours from
     `lampKit.color` and places frames with `lampKit.frame` from the rect it
     draws, so the geometry is stated once and redraws in any theme.
   - **Commits:**
     1. Serve the kit.
     2. Scale, ink and rule on frames.
     3. The structure classes, with a no-colour lint and a grey-theme test.
     4. The lit ground and tone.
     5. The nine templates, each in all seven built-in themes, both shapes,
        and each count's least and most: frames as listed, inside their
        surfaces, nothing overflowing, and no cover at no wash.
     6. The skill and docs.
     7. Marked done here.
   - **Records** from 0116, one each: the kit and its manifest; a frame's
     scale, ink and rule; the kit names no colour; canvas ground and tone;
     Vespers Candlelight is core's Vespers; a template passes in every
     built-in theme.
8. **Core's `design` key** (done: core 04753df0, 239e4a6c, 6f88d5ad,
   9c87c02d, 130f3a67, 11b2cefe, 38ff2038; Mac 574961d4, f8ca90a0, ff3a8c5a,
   8dee2c9a, d7fae2c0, fca45f5f; records 0125 to 0130, 0122 amended):
   - **What was measured.**
     - Read unsoftened, the sampler's cells equal the drawn cells to 0 of
       255 with nothing over the picture. Under the words, no unsoftened
       mark reads short of its judged contrast by more than 0.17%. Judged
       by pixels, the hairline rows read better than judged by 8% to 52%,
       since a hairline is an extreme of every cell it crosses: so their
       ceiling is the judge's own grain, each whole cell's drawn extremes
       the judged cell's laid under its cover, within 2 levels where taking
       the cover off loosens that by 8 levels or fewer. 72 marks, every one
       over the engraving and the halves, have no cell checked and are
       named.
     - Codex's first round found the still read at the design's units, a
       1,920-pixel still's hairline averaged away; read at its own pixels,
       hairlines every four pixels at 1,920 and 1,440 by 1,080 hold the
       floor, and fail it read scaled.
     - Read as designs, the templates first needed cover once: steps in
       Linen, widescreen, at grain 1, its accent numbers 0.21 and 0.18,
       which had read 4.54 and 4.57 softened. Grain only away from the ink
       (0122, amended) took it away: 4.58 and 4.62. `eachTemplateInEachTheme`
       then builds each slide's design as `use` gives it: all 166 drawings
       need no cover; with the old grain one does (0.22 and 0.18).
     - The validator's stack, its slide carrying a design: 348,600 bytes of
       405 KB, as without one. iOS Release builds of LampPresentationUI
       after core's first and fourth commits and Codex's first round.
   - the still as the ground, with no softening; item 7's "no cover" was
     judged on the softened path, so re-run `eachTemplateInEachTheme` with
     the still drawn as `design` draws it before relying on it;
   - the asset classes;
   - both validators;
   - the frozen shipped shapes extended;
   - an iOS Release build in the loop.

   Fable's build plan, 2026-12-01, with its claims checked against the code:
   - **Corrections.**
     - Shipped phones (1.2.1) fetch every file in `Presentations/Assets`,
       then prune what a block doesn't name. A still named only by `design`
       is downloaded and deleted on every pass, as videos already are; only
       new phones, which fetch by `LampPresentationLargeAssets.wanted`, can
       skip a class.
     - Page sources can't join `Assets` yet: what a page reads isn't named
       by the key, `with` hashes the page's path, and a page drawn in the
       library's shared `Assets` could bake any deck's pictures into a
       still. Pages stay in the writing's workspace, which doesn't sync, so
       there is no source class.
     - Three Mac places list a deck's files by its blocks:
       `LampWorkspaceFiles.paths(in:)`, `SlideThumbnail` and
       `WritingImportRequestSupport`. `render_deck`'s `plain` must drop
       `design`.
     - Today's `use` gives every design a background block, so a shipped
       phone lays its layout's words over cards drawn for frames.
     - Softening is three things: the sampler's blur and two blurred copies
       in the canvas.
   - **The key:** `design: {page, settings, still, drawn: {with, frames}}`,
     lenient. It is drawn where `still` is a safe path; a malformed value
     reads as absent, and both validators warn, never refuse.
   - **The still** becomes `plan.background`: a block Lamp makes, so every
     reader of the picture behind follows. No tint, wash, focus, motion or
     video is read for it. Softening becomes a field of the backdrop's look;
     a design's still is read and drawn unsoftened, one sample a design
     unit. Item 7's matrix is re-run on this path; if a frame then needs
     cover, the kit is tuned, never the judge.
   - **Assets:** one `LampPresentationSlide.assetPaths` names a slide's
     blocks' files and its design's still, and everything that lists a
     deck's files asks it. It lands before the commit that draws.
   - **Old phones:** a background block naming the still is written only
     where the design drew no frames. The remote's projection carries no
     picture for a framed design.
   - **Who writes it:** the agent pastes `use`, now `{design, composition,
     background?}`, and Studio writes it in item 10. No tool writes a deck.
     Nothing redraws by itself; `render_deck` notes a stale `with`.
   - **Commits:**
     1. Softening becomes the look's (a gate: if the unsoftened sampler
        can't agree with what is drawn, the plan comes back here).
     2. The key, read and written.
     3. A slide's files, asked in one place.
     4. The still drawn.
     5. The validator.
     6. On the Mac: the core bump and the three listings.
     7. `validate_deck.py`.
     8. `use` carries `design`, and the matrix re-run.
     9. `render_deck`'s stale note.
     10. The docs.
     11. Marked done.
     iOS Release builds after core commits 1 and 4.
   - **Records** from 0125: the design and its still; unsoftened (amends
     0071 and 0124); a slide's files in one place; pages stay in the
     workspace (answers 0114); `use` carries the design (amends 0115); a
     stale design is said, never redrawn.
9. The opt-in `plain` check (loosening 8). Done, Mac cc5ca64f, record 0132: the
   skill, format and tool ask for it only where a deck will be shown on a Lamp
   that doesn't know composition.
10. **Studio:** settings, re-render and the template gallery (done,
    2026-12-03; records 0133 to 0140). What it came to:
    - **Done:** kit pages drawn from the kit alone (0135); a still named for
      its bytes (0136); a design written whole once its drawing lands, its
      settings as controls, latest-wins (0133, 0134); one registry of holds
      for the asset prune, with Draw Again where another Mac's prune took a
      still (0137); Redraw Designs, offered after a theme edit, as one step
      (0138, replacing the planned redraw on the edit); the gallery (0139);
      the warning of a drawn design with no page or `drawn.with` (0140).
    - **Measured** (in the app, Release, quiet): an edit, from its asking
      to the deck holding its drawing, a median of 172 ms, and a drag
      settled 212 ms after its last step (G1, closed in 0134); the first
      drawing after Studio opens about 400 ms asked at once and about
      190 ms half a second on. Readying the session as a deck opened was
      ruled, measured to gain nothing, and removed (0133).
    - **Deferred:** commit 8, workspace pages in Studio, and with it
      `picture` controls (see the follow-ups); and the limits each record
      lists.

    Fable's build plan, 2026-12-02, its claims checked against the code:
    - **Corrections.** A deck built from a writing names it (`writingID`);
      only a standalone deck has no workspace. A drawing can't leave the main
      actor (`LampDesignRenderer` is `@MainActor`, as WebKit is): only
      encoding, hashing and writing move off. G1 summed the renderer's
      stages in tests and is not end to end. Undo is free for the deck, not
      for files. 0130 says a theme change redraws nothing; Studio will, so
      it is amended. A `picture` setting names a file no key names.
    - **Kit pages.** The kit ships nine six-line pages,
      `templates/<name>.html`; a Studio design stores `page:
      "lamp/kit/templates/<name>.html"`, drawn from the kit alone, serving no
      `Assets`, on any Mac. That answers 0114 for kit pages. A workspace page
      is drawn in Studio only where the deck's writing's workspace on this
      Mac holds it: commit 8, deferred to a follow-up. No `picture`
      controls in item 10.
    - **The still** goes to the library's `Presentations/Assets` as
      `<template>-<16 hex>.jpg` (0136), by `render_design`'s encoder and naming,
      through one function for both.
    - **The deck holds only a design whose still was drawn from its
      settings.** A control changes Studio's asked value; the deck changes
      once, when the drawing lands, through core's `write(design:altText:)`.
      Geometry is the page's; a frame's other fields merge three ways
      against `drawn.frames`. Undo restores a whole deck and redraws nothing.
    - **Redrawing** is latest-wins with no clock: one drawing in flight and
      one waiting a slide, applied only if the slide still asks for what it
      drew. A drag is one undo step. A setting redraws its design; a theme,
      type, ground or shape edit offers to: Studio says how many designs it
      left in the old look, and Redraw Designs draws them all as one step
      (0138). G1's tiers decide only feedback.
    - **G1, closed** after commit 5 (0134): measured end to end in the app,
      Release, quiet machine, from a setting's asking to the deck holding
      its drawing, a single edit takes a median of 172 ms (128 to 207 ms)
      and a drag of eight steps settles a median of 212 ms after its last
      (162 to 235 ms), under the 300 ms tier; the first drawing after
      launch takes about 2 s, the session's WebKit setting itself up.
    - **The gallery** draws its tiles in the deck's theme and shape, in
      memory, and inserts a drawn template as one undo step, with placeholder
      words in each frame and a plain layout from a nine-row table.
    - **Commits:**
      1. Model only: a design written whole, and the frame merge.
      2. Model: the latest-wins queue.
      3. Kit pages drawn from the kit alone.
      4. The still written into the library.
      5. Settings controls from the schema; then measure.
      6. Redraw Designs, offered after a theme edit (0138).
      7. The gallery.
      8. Workspace pages in Studio (done, Mac abc336a4 to 34e1cb86; 0154).
      9. Core and `validate_deck.py` warn of a drawn design with no `page`
         or `drawn.with`.
      10. Docs, and the plan marked done with the timing.
    - **Records** from 0133: a kit page drawn from the kit alone; Studio writes a design whole; a latest-wins redraw (closes G1's
      call); Studio redraws designs when asked, as one step (0138);
      geometry is the page's and the rest merges; the gallery inserts a
      drawn template; a design that can't be checked is warned of; and
      Studio draws a workspace page only from its deck's own writing (0154,
      replacing 0126).
11. **Frames sized together** (done: core b31af122 to 8d8c7431, Mac
    a029851b to 8ddc4d96; records 0141 and 0142). In place of the gate, one
    slide type, the banded table, with WebKit-set words, adopted only on G4:
    the owner closed that as decided on 2026-12-03, G4 not run (0141), for
    what set words would cost (a words digest decided in core and in
    Python, typing as an asynchronous redraw, a set slide losing its reveal,
    emphasis, PDF text and per-frame ink) against a small gain. Instead
    frames that belong together share one step down their sizes (0142):
    - a lenient frame key, `sizeWith`, written by the kit, for a table's
      heads and its cells, and a cards template's bodies;
    - drawn frames of words with no held picture or chart that give one
      name, two or more, take the deepest step any needs, each on its own
      ladder; a member no size can hold is drawn and said alone;
    - drawn over probes read with `overlayPreferenceValue`, the plan's
      gate, and the words drawn there reach the judge in one
      `ImageRenderer` pass; the `Layout` fallback wasn't needed;
    - the fit report's `sizedBy`, one `render_deck` note a group, two
      warnings in both validators, and the kit's reader at version 6, so
      every stored kit design reads stale until Redraw Designs (0138).
    - Codex: two rounds on core (an overlapping frame drawn in order; names
      keyed by their bytes, a member's width measured once), two on the
      Mac (a title read by its frame's scale, a group said only of two, a
      name kept by its bytes, the kit writing only a name; then clean).

## Gates

- **G1, render time.** The target is 150 ms warm per slide. Past 300 ms,
  Studio's re-render is debounced. Past 1 s, designs render at build time
  only.
- **G2, geometry.** Native words in frames read from the DOM stay inside the
  drawn surfaces on every template.
- **G3, drift.** Fingerprint the inputs, not the output bytes. Tests compare
  the sampled backdrop.
- **G4, snapshot judging** (not run: item 11 closed as decided, 0141). It must give the same verdict as the native judge
  on every frame of a native-words corpus, or WebKit-set words stop.

## Follow-ups found during item 8
- **Left from Codex's round 9 on item 8 (P3s):**
  - a frameless design's missing still is warned of twice, once as the
    design's ground and once as its fallback block's placeholder, in
    both validators;
  - the Python validator keeps an emoji join across two zero-width
    joiners, where Swift breaks;
  - the kit's grain picks its direction with `Math.round`, where the
    canvas stores ties to even, so a channel at the ink's own value can
    move onto it.
- **A property test for the judge, as an item of its own** (planner,
  round 8 on item 8; done, core e6cf9032 to 4d85cdf9): random cells,
  covers, bands and reveal subsets, and stills drawn at other sizes,
  judged against brute-force pixel truth, seeded, so the next case the
  judge gets wrong is found by a test rather than a review round. It
  found no new case; each of rounds 5 to 9's fixes, reverted, fails it.
- **Left from Codex's round 7 on item 8:**
  - a design still wider than 3,840 pixels is judged on a capped raster
    but drawn at its own size, so a hairline only the full size shows
    isn't judged (stills `render_design` writes are 1,920 wide);
  - Burmese spacing vowel signs such as `ကာ` join in the Python
    validator's count but not Swift's: it needs Unicode's grapheme-break
    property table, not general categories;
  - design settings set through the Swift API skip the decoder's limits
    (a NaN number fails to save; 201 characters is lost on reopen);
  - render_deck's notes should choose pictures from the slide's plan, not
    its blocks, for a held picture whose poster is the design's still.
- **Left from Codex's last round on item 10 (a P3):** `validate_deck.py`'s
  `safe_asset_path` trims with Python's `strip`, which keeps a zero-width
  space core's trimming takes away, so a path of `Assets/` and one is read
  apart; the two validators' trimming should agree, with the case in the
  agreement test (done, Mac 059ace7c: every trim in the script is
  Foundation's set, with a path's length, a Strong's key's first letter and
  typed quotation marks read in characters). Codex's round on it found
  path syntax read two ways, by code points in the script and the walk and
  by characters in `isSafeAssetPath`, as item 3's rounds did again; closed
  by one rule in both (core e9ebaf3e, Mac fa16a49f): a safe path starts
  with no mark, and each of its `/`, `\`, `:`, `~` and `.` is a whole
  character, nothing marked on it or joined to it, so every path either
  passes reads the same both ways.
- **`render_animation` and prepared videos still name their outputs by eight
  hex digits** (found in item 10's fourth commit, 0136): at 32 bits two
  different outputs of one name can meet in a shared folder. A follow-up
  outside item 10: sixteen, as a design's still now is (done, Mac 90cb9725,
  core 442f7e1d: both name by sixteen, each name cut under 255 bytes, and
  `prepare_video` still lists an earlier prepare's eight-digit files; no
  deck file is renamed).
- **Workspace pages in Studio** (item 10's commit 8; done, Mac abc336a4 to 34e1cb86;
  0154): Studio finds the deck's writing's workspace on this Mac by
  `writingID`, opens its `Assets` from the library following no link, and
  draws there, writing the still into the library, with the fingerprint
  and still `render_design` gives; says why where the workspace or page
  isn't here, and draws the design as stored; takes such designs into
  Redraw Designs and the old-look count; and says a design whose page no
  longer gives its `drawn.with` and offers Draw Again. 0133's write and
  0138's batch stand as they are.
  - Follow-up: a `picture` control for workspace designs, a menu confined to
    the workspace's `Assets`.
- **Fragile tests**, failing now and then in the Mac's full suite and
  passing alone: `aSeeThroughVideoGetsNoRange` (the encoder's
  -11800/-12815), and `textNotYetReportedIsDeliveredAsThePageIsLetGo`,
  from the writing editor's TipTap work, which the coordinator takes after
  item 10.

- A share chart with many slices on one side lifts its first labels above its
  area, even in a layout's own slot. A per-kind least height would let a probe
  catch it.
- Core's image cache holds 64 entries, and the golden deck has 91 pictures.
- The first sight of an unseen slide in Studio's strip costs 60–130 ms once.
- `LampAnimationWebGPUTests` and `LampAnimationCaptureTests` time out under
  load on the renderer's wall-clock `readyTimeout`. Done with item 2 (Mac
  c52ebfe0): `readyTimeout` is an option beside `frameTimeout`, either may
  be `.infinity` for no ceiling, and every suite that renders a page
  (these two, `LampAnimationRendererTests` and `LampAnimationThreeTests`,
  which failed the same way in the full suite) passes that under a
  five-minute time limit, but for the tests of a timeout itself.
- `Refusal.moving` is no longer produced. Done with item 3: the case and
  its message are gone from core, once origin's Mac and iOS named it
  nowhere.
- Found during item 6, and older than it: a deck in a subfolder has its
  pictures found in two places. `lamp-mcp --render-deck` resolves them
  against the deck's own folder (`DeckPreviewSupport.swift:286–296`), while
  the MCP deck tools, given a deck by `path`, resolve them against the
  workspace's top (`DeckToolSupport.swift:418–421`). They should agree;
  once they do, `render_design` can take a deck in a subfolder, which it
  refuses for now (0115). Done, Mac d394fa6f, core a3b40328: beside the
  deck, as the deck format, the library, Studio, the phone and the
  skill's validator read; no deck in the wild stood in a folder the tools
  read, so none resolves differently. `render_design` draws a page in the
  `Assets` beside such a deck and writes its still there.
- Found in item 3's second round, and older than it: `render_deck` and
  `survey_backdrop` draw a picture missing beside the deck from the
  library's `Presentations/Assets` when one there has its name, while
  `validate_deck` says it is missing, a deck at the top as well as one in a
  folder.

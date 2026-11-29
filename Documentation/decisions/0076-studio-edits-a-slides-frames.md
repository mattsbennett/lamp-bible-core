# 0076. Studio edits a slide's frames

Status: Accepted, 2026-11-28. Built (core:
`LampPresentationComposedPlan.home(of:)`, `LampPresentationFrame.unitRect`,
`LampPresentationTheme.frameColorNames`, `frameColor(_:)`'s hex spellings,
the validator's hex-named highlight, held by
`LampPresentationCompositionAccessorsTests`; `lamp-bible-macos`:
`SlideStudioFrames.swift`, `SlideStudioUndo.swift`,
`LampDeckEditHistory.Interaction`, the deck skill's `validate_deck.py`,
`render_deck`'s notes from 0071's `verdicts`, held by
`SlideStudioFramesTests`). Planned by
Fable (`../SlideCompositionPlan.md`, item 7), on 0058's frames and 0071's
backing, rule and ink.

## Context

Since 0058 Slide Studio could edit an arranged slide's words and take its
arrangement away, but not see its frames or change them: which frame a
block stood in, and since 0071 each frame's backing, rule and ink, were
the deck agent's alone. The Arrangement section said in a sentence that
the slide was arranged.

## Decision

### Frames

Studio shows a slide's frames, puts a block in one, and sets each frame's
look. It neither adds nor moves a frame.

- **Core says where a block is drawn.** `composedPlan.home(of:)` gives the
  drawn frame a block is in, whether it names that frame or joined it; the
  credit; the picture behind; or nowhere. Studio reads it, rather than
  re-applying 0058's tolerant placement for itself. `frame.unitRect` is a
  frame's place, and `theme.frameColorNames` the names a frame's `ink` or
  backing `color` may give: the theme's three, then its highlights by name.
- **A hex spelling is always a colour.** `frameColor(_:)` reads `#RRGGBB`
  as the colour it spells before it looks for a highlight of that name, in
  Swift and in the deck skill's Python alike, so a grey picked as
  `#999999` in Studio's colour well is grey even where a highlight is
  named `#999999`. Such a highlight is left out of `frameColorNames`, and
  both validators warn of its name, on the deck's theme and a slide's.
- **Outlines on the preview.** Each drawn frame is outlined and named over
  Studio's preview, dashed, with the frame being worked on lit in the
  accent. A view setting, "Show frames on the slide", on by default, kept
  for the Mac and not in the deck. Studio draws them over the canvas; the
  canvas never does, so a presentation, thumbnail or PDF can't show one.
- **The frame being worked on** is one per window: the frame of the block
  whose words have the keyboard, a frame chosen in the Arrangement section,
  or the frame a block stands in after a Frame menu choice, whichever came
  last. A block's frame there is where it is drawn, or will be once it has
  words, so an empty block and one with the block before count too. It
  stays when the keyboard leaves the words, so it stays lit while its
  controls are used. The preview lights it and the Arrangement section
  edits it, both through `SlideStudioFrames.activeFrame`: where the slide
  draws it, else the slide's first frame, from the moment a slide opens.
- **A Frame menu on each block of words**, beside its role. It lists each
  frame the slide draws, and "With the Block Before", which takes the
  block's `frame` key away so it joins the frame of the block before it.
  The menu is labelled where the block is drawn (`home(of:)`), and checks
  the frame the block names where the slide draws it, else "With the Block
  Before"; a block naming a frame the slide doesn't draw is drawn with the
  block before, and is shown so. A block with no words yet is drawn
  nowhere, so its label says where it will go once it has some.
- **Each frame's look.** For the frame being worked on: its ink; its
  backing's form, padding, corner radius, colour and opacity floor, and a
  plate's fit;
  and its rule's edge and weight. Every range is core's
  (`LampPresentationFrameBacking.paddings`, `radii`, `opacities`,
  `LampPresentationFrameRule.weights`, and their defaults), and a number
  is held to it and rounded as its slider steps, so Studio never writes a
  value either validator warns of. An ink or a colour is Lamp's own (no
  key), a theme colour by name, or any `#RRGGBB` from a colour well. The
  floor is off (no key: solid for a plate, as the words need otherwise)
  until asked for, and turns on at the value that draws the same.
- **The file says only what was asked.** A default form (`auto`) or fit
  (`text`) is written as no key, a backing left empty is taken away, and
  a rule of no edge is no rule. A value Lamp couldn't read, set anew, is no
  longer remembered as unreadable, so its warning goes.
- **A fit is a plate's.** Only a plate fills its frame; a shade and Lamp's
  own cover lie around the words whatever their fit, and both validators
  warn of a fit on one (0071). So Fit is offered only for a plate, is not
  set on anything else, and is taken away when a plate becomes a shade or
  Lamp's own.
- **One gesture, one undo step.** Studio's undo gathers changes that come
  within 1.2 seconds of each other, which suits typing and nothing else: a
  slider's drag that paused was split, and two choices made quickly were
  joined. So a control says what its change comes from as it writes
  (`SlideStudioUndo.write`, `LampDeckEditHistory.Interaction`): a choice is
  a step of its own, a drag one step however long it pauses, and a colour
  well's run of changes one while they come close together. Typing says
  nothing and is gathered by time as before, but never into a control's
  step. A write that changes nothing says nothing, so it can't hand its
  gesture on. Any Studio control may write so; the window's undo reaches
  it as `slideStudioEditHistory` in the environment.
- **Studio doesn't judge readability.** Whether a colour reads, and what
  cover it needs, are the canvas's to settle (0071), and Studio shows what
  the canvas draws. No Studio file calls `contrast(`, `treatment(` or
  `plainLook(`, and a test reads the sources to hold it.
- **Studio says what Lamp made of the asks,** from the canvas's own
  verdicts (0071), read from the preview's preference: under the ink, "Not
  readable here; Lamp is using …", or that the slide's own ink isn't
  readable, or that an ink stands short with nothing better; under the
  backing's colour, that its words don't read on it and what Lamp laid
  instead, or that it laid none; under the rule, that it reads in no
  colour Lamp has. An ink name Lamp couldn't read is named, as
  `render_deck` names it, and where the colour in its place reads, the
  line says only that the name is unknown. A contrast short of its target
  is written rounded down to a tenth, never up to the target. The lines are of the slide the preview shows,
  read by its id, so a duplicated slide has its own. It words
  them; it never reaches one, and `render_deck`'s notes are worded from the
  same verdicts.

## What follows

- An author can ask for a colour that doesn't read; Lamp overrules it on
  the slide as for an agent, the preview shows Lamp's choice, and the line
  under the control says so.
- A slide's own ink is said in its frames' lines, where a frame takes it;
  a slide laid out by its layout has no frames, and no line.
- Every Frame menu choice is a valid deck, but not every one is free of
  advice. Both validators warn of a citation that then credits passages in
  two frames (0070), and of a frame left with no words; the fix is the menu
  again. Studio offers every frame rather than hide a choice that is
  right once the next block moves too.
- A frame's place and size, its alignment, anchor and prose size, and its
  type are still the deck agent's.

## Rejected

- **Dragging frames on the preview:** deferred until the owner has seen
  agent-built slides; a frame's place is a design choice the agent makes
  against the picture.
- **Adding or removing frames in Studio:** with no way to place one, a new
  frame would stand where Studio guessed.
- **Outlines drawn by the canvas behind a flag:** a flag left on would put
  them in front of a room.
- **Selecting a block by the pointer over it:** moving to the Arrangement
  section passes over the blocks above, and would change the frame being
  edited on the way.
- **A highlight that wins over a hex spelling:** a colour picked in the
  well would draw as whatever a highlight of that name holds.
- **A longer burst for controls:** a slower drag would still split, and
  quick choices would join more often.

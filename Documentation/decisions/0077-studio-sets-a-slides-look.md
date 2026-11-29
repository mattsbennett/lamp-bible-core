# 0077. Studio sets a slide's look

Status: Accepted, 2026-11-28. Built (core:
`LampPresentationSlideThemeChoice`, `LampPresentationSlide.themeChoice(over:)`
and `setThemeChoice(_:over:)`, held by `LampPresentationSlideThemeChoiceTests`;
`lamp-bible-macos`: `SlideStudioLook.swift`'s `StudioTypeControls`,
`StudioTypeEdit` and `StudioSlideLook`, held by `SlideStudioLookTests`).
Planned by Fable (`../SlideCompositionPlan.md`, "Items 6 and 7 at build
level", item 7, Look).

## Context

A slide could carry a theme of its own (record 0065), and a deck, a slide
and a frame could set type by role (record 0066), but only an agent could
write either: Slide Studio saved them as written and offered no control.
Shipped iPhones read synced decks and ignore what they don't know.

## Decision

**A slide's theme is Deck's, Inverted or Custom,** read from what the slide
carries (`themeChoice(over:)`), never stored, so a slide an agent wrote is
one of the three as well.

- **Deck's** leaves no `theme` key at all. Leaving Inverted, it takes the
  ground back too, since Inverted set it; a ground chosen alone in
  Background stays.
- **Inverted** writes `backgroundColor` as the deck's words' colour and a
  theme giving the deck's ground as the words' colour, and nothing else. It
  is that exact shape: a theme giving anything more is Custom. It is offered,
  and recognised, only where both of the deck's colours are `#RRGGBB`, since
  the ground it writes must be one.
- **Custom** keeps the theme the slide has, or an empty one from Deck's,
  and changes nothing drawn. It is marked by `highlights` being given,
  empty where the slide sets none (`markAsCustom`), on choosing Custom and
  on every edit in it. Inverted's theme never carries it, so taking back an
  accent set on an inverted slide made Custom leaves it Custom, and only
  the choice changes the choice.
- **Why an empty `highlights`:** the mark must change nothing drawn and pass
  both validators quietly. An empty set lays no highlight over the deck's
  (`applying(_:)`, and `drawn_theme` in the deck skill), so the drawn
  theme and the reading theme are the ones the slide had, and both
  validators check only the highlights it gives. A theme that gives nothing
  else is drawn as no theme (`givesNothing`): `groundInk(over:)` gave a
  palette to any slide with a theme, which turned a deck accent or
  highlight under 3:1 on its own ground into the words' colour the moment
  Custom was chosen (Codex). It also says what Custom is, a slide with its
  own palette that may set none yet.
- **Leaving Custom** drops the slide's own highlights, so in the same change
  what names one the deck doesn't give is resolved: an emphasis takes the
  accent, as one naming none does, and a frame's `ink` or backing `color`
  takes the colour itself, which a frame may give as `#RRGGBB`. A name the
  deck gives too stays, now the deck's colour, and so does a frame colour
  spelt as one of the theme's names (`foreground`, `background`,
  `accent`) or as hex, which `frameColor(_:)` reads before any highlight
  of that name.
- **"Use the Deck's" is offered on a highlight only where the deck gives
  it.** One only the slide gives has no deck colour to go back to, and
  taking it away would orphan what names it.
- Custom shows the slide theme's words' colour, accent, each of the deck's
  highlights by name (and any only the slide gives), its two faces, and its
  type. Each well shows what the slide draws where it gives nothing: a
  highlight on its own ground, through `groundInk(over:)`, Lamp's choice
  where the deck's doesn't read.
- **The ground stays in Background,** beside the choice, as it stays beside
  the theme in the deck: a phone that knows no slide theme draws it.

**Type controls by role** (`StudioTypeControls`) offer only what
`LampPresentationTypeRole` takes: each role's own weights, case on headings
and citations, never on body text, tracking on headings and citations,
leading on body, and a frame's title scale.

- **Nothing written is clamped or read as absent.** Each number's range is
  core's (`LampPresentationResolvedType.trackings`, `leadings`, `scales`),
  stepped by 0.01, or 0.1 for scale, and snapped to a hundredth inside it,
  so a stepper's sum never writes 0.13000000000000003.
- **Unset is the layer beneath,** shown by name ("Lamp's" for the deck,
  "Deck's" for a slide) with its value, and every control can go back to
  it. Taken back, a value leaves no key, an emptied role goes, and an
  emptied `type` with it.
- **One control serves every layer:** the deck's look pane, a slide's
  Custom theme, and, through `inherited`, `inheritedName`, `roles` and
  `showsScale`, a frame's type row.

**Every edit is one change to the slide or the deck,** so it is one step to
undo, and each is clean in both deck validators and opens in the shipped
phone's frozen shapes; the tests walk every choice from four starting
slides over every built-in theme, and every value each control offers.

**No line reports whether a slide reads.** That waits for core's verdicts
(the plan's item 7, first step), which Studio and `render_deck` will both
format.

## What follows

- **An inverted slide whose deck's theme changes is Custom,** with the old
  colours: a slide's theme is kept as written when the deck's changes
  (record 0065). Choosing Inverted again turns the new deck's over.
- **The shipped iPhone draws an Inverted slide as the deck's own.** Its
  build (1.2.1, build 2, 2026-11-16) was made against core `6efbafa`, which
  predates a slide's `backgroundColor` (`6d572da`, 2026-11-22): it draws
  every slide on the deck's ground in the deck's colours. So an inverted
  slide reads there, plainly, and isn't inverted. A phone built from
  today's code draws the ground through `groundInk(over:)`, as the Mac does.
- **Custom from Deck's writes `"theme": {"highlights": {}}`,** drawn as the
  deck's.

## Rejected

- **Storing the choice** in a key of its own: it could disagree with the
  theme beside it, which is what every app draws.
- **Writing the accent drawn on the inverted ground** to mark Custom, as
  first built: where the deck's accent doesn't read there it wrote the
  words' colour, and a duotone picture, which takes the accent, went flat
  (Codex).
- **A marker key of its own**, such as `"custom": true`: a new key in the
  format and both validators, for what an empty `highlights` already says.
- **Inverted following the deck,** re-derived when the deck's theme
  changes: it needs a stored marker, and record 0065 keeps a slide's own as
  written.
- **The ground in Custom:** it would move a value a shipped phone draws into
  the part a shipped phone ignores, in the editor if not in the file.
- **Sliders for tracking, leading and scale:** a drag writes a value for
  every point it moves, few of them on a step; a stepper writes only steps.

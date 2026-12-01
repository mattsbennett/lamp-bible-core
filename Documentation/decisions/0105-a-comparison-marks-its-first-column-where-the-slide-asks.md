# 0105. A comparison marks its first column where the slide asks

Status: Accepted, 2026-11-30. Built (core: `LampPresentationComparisonMode`,
the slide's lenient `compare`, `markingComparison`, the column bound
`LampPresentationComparison.mostWords`, `comparisonProjection` and the
remote's `sent`, the validator's `compare` and length warnings, held by
`LampPresentationVariantTests`; `lamp-bible-macos`: the deck skill's
`validate_deck.py`, held by `DeckValidatorAgreementTests`, the presenter's
`sentNext`, and Slide Studio dropping `compare` with the comparison, held
by `SlideStudioLookTests`). The slide design layer plan's loosening 5
(`../SlideDesignLayerPlan.md`).

## Context

A `comparison` marks the words in which a two-column slide's columns
differ. It came before these records. With two columns, each is marked
where the other lacks a word. With three or four, the first is the
reference: it is left plain, and each other column is marked where it
departs from the first. Set against every other column at once, the first
had been marked wherever any of them reordered a phrase.

The owner's golden deck (library deck 3583373A) compared four
translations and wanted the first marked too, where it was the odd one out.
Its agent wrote its own word diff, with a majority rule, and drew the
marks into a background.

## Decision

A slide may give `compare`: `first`, `majority` or `each`. A word is
*kept* against another column where the one longest run of words the two
share in order, as the comparison already finds it, keeps it. It *departs*
from that column where it isn't kept. Each pair of columns is aligned once,
and both sides read from that one alignment.

- **`first`**, what a slide that names none draws: the first column is
  plain, and each other column is marked where it departs from the first.
- **`majority`**: as `first`, and the first column is marked at each word
  that more than half of the other columns depart from: both others of
  three, or two or three of four.
- **`each`**: every column is set against every other, and a word is
  marked where any other column departs from it.

With two columns every mode marks alike: each column where the other
lacks a word, as before.

- **The default stays `first`.** A phone that knows no `compare` marks the
  first column plain whatever the slide says. With `majority` as the
  default, every comparison of three or four columns would be marked one
  way in the room and another on a shipped phone. Opt-in confines that to
  a slide that asks.
- **Lenient.** `compare` is a `LampPresentationLenient` value: a mode this
  build doesn't know, or a value of the wrong shape, reads as `first` and
  is remembered as unreadable. A phone built before the key decodes a slide
  with synthesized `Codable`, which skips a key it doesn't know.
- **Both validators warn, never err,** of `compare` on a slide that draws no
  comparison, and of a mode Lamp doesn't know.
- **A column of more than 500 words marks nothing.** Where any column of a
  comparison reads more than 500 words, the slide marks nothing, in every
  mode, two columns and `first` included (`mostWords`, enforced once where
  the columns are read). Both validators warn at the slide's `variant`
  that a column is too long to compare. A readable column holds a few
  dozen words. The comparison is worked out while a deck is validated (the
  reveal plan marks it), and two things grow with a column: the table that
  aligns two columns, quadratic in their lengths (Codex put two 5,000-word
  columns at about 191 MiB, round 1), and the marks, one emphasis entry a
  word. Round 1's bound was on the table, 250,000 cells, and it let through
  a 20,000-word first column against two one-word ones, whose table is
  small but whose `majority` or `each` makes 20,000 entries (Codex, round
  2). A bound on each column bounds both. It changes `first` too: a slide
  that once marked a very long column now marks nothing, and says why.
- **The Python validator counts a column's words as Swift does,** character
  by character as emphasis reads them (`characters`): composed, with
  whatever Swift's characters keep on the one before kept there too, every
  mark, a zero-width joiner or non-joiner, an emoji modifier, a tag
  (`extends_grapheme`). Counting by code point broke pointed Hebrew at its
  points: 125 copies of בְּרֵאשִׁית counted 500 in Python and 125 in Swift
  (Codex, round 2). Keeping only marks then broke Persian at its
  non-joiner: 300 copies of می‌رود counted 600 (round 3). So `characters`
  now follows Swift's grapheme extension as a class, and emphasis gets it
  too. What it still lacks needs Unicode data the standard library hasn't
  got (an emoji joined by a ZWJ, a flag's pair, prepended marks, Indic
  conjuncts), and none of those moves a word boundary.
- **Worked out once a slide.** `markingComparison` remembers the last 32
  slides it marked, by value (`LampPresentationComparisonMemo`, behind a
  lock). A reveal plan marks twice, the canvas and the presenter at every
  step, and the presenter sends a remote the current and next slides every
  second, with or without a remote. Codex measured 100 to 180 ms for a
  four-column `each` of 320 to 500 words a column (round 3). An unchanged
  slide is now given its marks again; a changed one is worked out anew. In
  core, not the Mac, so every caller is served: the canvas, the reveal
  plan, the validator, `sent` and `sentNext`.
- **A remote is sent the marks, not the comparison.** The presenter sends
  a remote a comparison as its `comparisonProjection`: `markingComparison`
  with `variant` and `compare` set to nil, the marks written in as
  emphasis entries after the author's own. `variant` only ever drove the
  marks on a two-column slide. `LampPresentationRemoteState.sent` projects
  the current slide before anything else, so an arranged one beside its
  layout's projection goes the same way, and the Mac's presenter does the
  same for the next slide (`sentNext`). Before this, a remote that knew no
  `compare` marked a `majority` slide as `first`. With `revealsEmphasis`
  and a clip that plays on a click, it then counted one step fewer, and
  offered the clip a click early. A remote with no bound would mark a
  long column the room sees unmarked (Codex, round 2). The projection's
  blocks are the very blocks the canvas draws the slide with, so its reveal
  plan and its drawn runs are the slide's, the author's own entries and a
  named occurrence included: where an author's entry and a mark name the
  same word, the letters already taken draw nothing more. A property test
  holds this over every mode and long columns.
- **Slide Studio has no control for it yet.** It drops `compare` with the
  comparison when the comparison is switched off, and when the layout
  changes to one with no comparison. That drop is in the layout's own write,
  so it is the layout's own undo step, not an edit after it that joined
  whatever came before (Codex, round 2). The checkbox, the layout picker
  and the Form menu all write as choices. One function,
  `StudioFormEdit.setting`, is the only place Studio writes a slide's
  `variant`, and it clears `compare` whenever the form isn't a comparison:
  the Form menu's Statement and Word had left it behind (round 3, the third
  round to find a write of `variant` that mishandled `compare`). A test
  holds that it stays the only one. No warning is left that Studio can't
  clear.

## What follows

- **A presentation remote no longer diverges from the room**, however old
  it is: it is sent the marks as emphasis, which every Lamp draws. Only a
  deck file opened in a Lamp built before `compare` draws `first`, and
  without the bound on a column. The default stays `first` for that case.
- **A remote that draws comparisons sees no comparison to mark,** only
  emphasis, so it can't tell the marks from the author's own. Nothing a
  remote does depends on telling them apart.
- **`each` marks the most**, since one column's reordering marks the words
  it moved in every other column. That is why it isn't the default either.
- **Turning the comparison off and on in Studio loses the mode.** It takes
  a slide whose agent chose a mode, and Studio's undo brings it back.

## Rejected

- **`majority` as the default** (the analysis's recommendation): the room
  and shipped phones would differ on every comparison of three or four
  columns.
- **A new `variant`:** an older Lamp would draw the slide as plain columns
  with no marks at all, where a mode it ignores still marks as `first`.
- **A bound on the alignment table alone** (round 1): it bounded memory but
  not the marks. See above.
- **Sending a remote the marks while keeping `variant`:** a shipped phone
  would mark the slide again, its own way and with no bound on a column,
  over the marks it was sent.

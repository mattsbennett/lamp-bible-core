# 0100. The deck validator is a function a check, held to a stack budget

Status: Accepted, 2026-11-30. Core, item 1 of the slide design layer plan
(`../SlideDesignLayerPlan.md`): 82250eb (the pin), 7cc9d8d (the move) and
a523f40 (the split), held by `LampPresentationDeckValidatorPinTests` and
`LampPresentationDeckValidatorStackTests`.

## Context

`LampPresentationDeckValidator.validate` was one function of about 550
lines, every deck, slide and block check in its body. Its Debug frame was
200,064 bytes. Under it, a composed slide's attribution path
(`attributionIssues`, `layoutReading`, `composedPlan`, `plan`) went another
308 KB deeper.

Swift Testing runs tests on threads with 512 KB of stack. During slide
composition's item 8 that ran out twice, with SIGBUS, in the Mac's
`DeckValidatorAgreementTests`. Both times the cause was a change of a few
KB to `validate`. The workarounds were to split that suite's fixtures into
helpers, and to move a check into a closure, since a closure's frame is its
own and a helper function's growth landed in `validate`'s. Studio now
validates off the main thread (Mac 93e9be6e), and iOS decodes decks on sync
threads, which are also 512 KB.

Measured before the change, by painting the stack of a 512 KB thread under
the call and reading back the lowest word written: the worst slide measured
(two columns of passages and citations in frames, a chart in a frame with a
backing and a rule, a picture behind) reached 502,728 bytes in Debug, 21 KB
short of the thread's end. In Release it reached 190,688 bytes: 186 KiB of
512, a real margin, so the hazard is mainly Debug's, in tests and
development builds.

## Decision

`validate` is a short driver over four functions, each `@inline(never)` so
an optimiser cannot merge their frames back. Each appends to one `inout`
list, in exactly the old order:

- `deckIssues`: the deck's fields, theme, notes and slide IDs;
- `slideIssues`: a slide's ID, blocks, notes and composition;
- `slideContentIssues`: the rest of a slide's checks, from what it doesn't
  draw to its block IDs;
- `blockIssues`: one block's checks.

The driver itself asks the deepest calls and hands their answers down: a
slide's `composedPlan`, its `layoutReading`, its `revealPlan`, and its
`attributionIssues`, which run between `slideIssues` and
`slideContentIssues` as before. None of them then sits under a slide's
checks. The attribution call is what splits the slide's checks in two:
kept in today's order, it falls between the composition and the rest.

The helpers (`attributionIssues`, `compositionIssues`, `heldChartIssues`
and the others) are unchanged, and so are the rules. The Python mirror,
`validate_deck.py`, is untouched.

The validator moved first, verbatim, from `LampPresentationDeck.swift` into
`LampPresentationDeckValidator.swift`.

## Measured

Same slide, same thread, on this Mac:

| | Debug | Release |
|---|---|---|
| One `validate` | 502,728 | 190,688 |
| Split, attribution under `slideIssues` (a prototype) | 416,248 | 182,272 |
| Split, deepest calls from the driver (landed) | 331,368 | 140,000 |

Debug frames after the change: `validate` 28,688, `slideContentIssues`
82,064, `blockIssues` 74,672, `deckIssues` 14,512. The prototype's
`slideIssues` was 111,584 and the attribution path under it was the
deepest. Hoisting only the attribution still left `revealPlan` (283 KB on
its own) and `layoutReading` (246 KB) under the slide's 98 KB frame, at
393,288. Of the 331,368 landed, 308,616 is the attribution path alone.

## What follows

- **The pin.** `LampPresentationDeckValidatorPinTests` holds the whole
  ordered answer (severity, path, message) for two decks that trip 119 of
  the validator's messages, against
  `Tests/Fixtures/LampPresentationDeckValidatorPin.txt`. It was written
  from the single function before the split, which then left it
  unchanged. Swapping two checks fails it.
- **The budget.** `LampPresentationDeckValidatorStackTests` runs `validate`
  on that slide on a 512 KB thread and holds the painted depth to 405 KB,
  1.25 times the landed figure, rounded up. Putting the single function
  back fails it. A second test checks the painter sees stack it was shown.
  Nothing is timed. Release isn't tested; its numbers are here.
- **The 160 KB the plan first named is not reachable here.** What remains
  is the shared plan getters' own Debug frames: `composedPlan` 100,208
  bytes, `plan` 87,008, its `place` closure 61,216, `layoutReading` 21,600
  (each reaching 226, 128 and 246 KB on its own), and `compositionIssues`
  65 KB. They are renderer code both apps share. Shrinking them is item 1b
  of the plan.
- A check added to the validator goes in the function its subject belongs
  to. A deep call (a whole-slide plan) is asked in the driver and passed
  down rather than asked under a slide's checks.

## Rejected

- **Larger test stacks.** They would have silenced the crashes, and hidden
  the same depth on the phone's sync threads and Studio's background
  validation, which a test can't enlarge.
- **Boxing locals**, moving large values to the heap to shrink frames. It
  treats a symptom one value at a time, Debug frames come from
  temporaries more than from named locals, and a later edit undoes it
  silently.
- **Validating on the main thread**, whose stack is 8 MB. Studio already
  validates off it (Mac 93e9be6e), the phone decodes on its sync threads,
  and a deep stack is no reason to block the interface.
- **A 160 KB budget now.** The split measured 416 KB with attribution
  under a slide's checks and 331 KB with the deepest calls in the driver.
  The floor is the attribution path's 308 KB, all in helpers and getters
  that this change moves unchanged.

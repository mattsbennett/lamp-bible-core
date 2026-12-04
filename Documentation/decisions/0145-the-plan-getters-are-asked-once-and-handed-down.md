# 0145. The plan getters are asked once and handed down

Status: Accepted, 2026-12-03. Core, item 1b of the slide design layer plan
(`../SlideDesignLayerPlan.md`), planned by Fable. Amends 0100's budget.
Held by `LampPresentationPlanPinTests` (with
`Tests/Fixtures/LampPresentationPlanPin.txt`), the validator's pin and
`LampPresentationDeckValidatorStackTests`.

## Context

0100 split the validator into a driver and four checks, and held it to a
405 KB stack budget in Debug: a test's thread, a phone's sync thread and
Studio's background validation all have 512 KB. What was left was the
shared plan getters, which 0100 left to this item. Since then slide
composition's later items had grown them, and `validate` reached 348,952
bytes on the stack test's worst slide.

Measured afresh, the depth came from nesting more than from any one frame:

- `composedPlan` asked `plan` from inside its own 104 KB frame;
- `attribution` asked `composedPlan` and then `layoutReading`, which asked
  `composedPlan` again;
- `revealPlan` asked `composedPlan`, then `attribution` (two more), then
  `playedClip`, whose `pictureBeside` asked it once more;
- the validator's `attributionIssues` asked `attribution` and then
  `layoutReading`.

So for a slide revealed in steps, one `validate` built its composed plan
nine times, each under a frame that a build higher up was still holding.

## Decision

**Each plan is asked once and handed to whatever needs it next.** Every
public getter keeps its signature and its answer. Each becomes a thin
wrapper over an internal function that takes what it needs:

- `composedPlan(over: plan)`;
- `layoutReading(composed:)`;
- `laidOutAttribution(plan:)`, asked of a slide already read as its layout
  reads it, so it never asks for the composed plan or pays for its frame;
- `revealPlan(plan:composed:attribution:)`;
- `playedClip(behind:beside:)`.

Each of these is `@inline(never)`. Asked one after another, a getter goes
only as deep as the deepest thing it asks, not the sum of them.

**The validator's driver asks each plan once** and hands them down:

- the slide's plan, its composed plan and its reading;
- the reading's plan;
- the attribution;
- the reveal.

`attributionIssues` is handed the reading, its plan and the attribution.
`slideContentIssues` is handed both plans. The checks themselves are
unchanged.

**It stops at half the thread.** Item 1b offered two more steps: splitting
`plan` into a function for each layout, and hoisting `place` out of
`composedPlan(over:)`. Those were only to reach 256 KB. Handing the plans
down reached 235,664 bytes, and 234,288 once Codex's round had the
drawn frames found once, so neither was taken.

## Measured

On the stack test's worst slide, in Debug, on this Mac, by painting a
512 KB thread under the call. Each figure is in bytes, and three runs of
each gave the same number:

| Commit | `validate` | `composedPlan` | `plan` | `layoutReading` | `attribution` | `revealPlan` | `layoutProjection` |
|---|---|---|---|---|---|---|---|
| Before (4cd89207, the pin) | 348,952 | 237,560 | 135,112 | 259,672 | 283,080 | 296,856 | 286,392 |
| Getters handed down | 270,704 | 183,072 | 135,112 | 184,320 | 204,832 | 193,808 | 200,288 |
| Validator handed down | 235,664 | 183,072 | 135,112 | 184,320 | 204,832 | 193,808 | 200,288 |
| Drawn frames found once (Codex) | 234,288 | 181,696 | 135,112 | 182,944 | 203,456 | 192,432 | 198,912 |

These are the figures with the process warmed. The first `validate` in a
process goes deeper, through something it sets up once: 245,736 bytes on
the last row, measured with nothing run before it. The stack test runs
`validate` once, so it may read either.

Of the handed functions, measured alone:

| Function | Reach |
|---|---|
| `composedPlan(over:)` | 169,488 |
| `layoutReading(composed:)` | 155,272 |
| `laidOutAttribution(plan:)` | 6,184 |
| `revealPlan(plan:composed:attribution:)` | 66,320 (was 238,512 while it still asked `playedClip`) |

Debug frames, from the prologues in the object files:

- unchanged:
  - `composedPlan(over:)`, 102,928, from the getter's 104,304;
  - its `place`, 62,576;
  - `plan`, 93,152;
  - `layoutReading(composed:)`, 23,488;
- `validate`'s driver, from 30,464 to 66,800, since it now holds both plans
  and what it hands down;
- `slideContentIssues`, from 103,840 to 95,888;
- `attributionIssues`, from 35,344 to 30,784.

The deepest path is now the driver over `composedPlan(over:)`.

Release wasn't measured: 0100 has its figures, and its margin was already
real.

## What follows

- **The budget** is 1.25 times the warmed figure, rounded up to a KB:
  286 KB, down from 0100's 405. The first call's 245,736 is well inside
  it. Putting the nesting back fails it: the attribution asked again
  under `attributionIssues`, or `playedClip` under the reveal. A budget
  from the first call's figure, 300 KB, would let either back unseen.
- **The plan pin** holds what seven getters answer:
  - `plan`, `composedPlan`, `layoutReading`, `attribution`, `revealPlan`,
    `layoutProjection` and `playedClip`;
  - for the validator pin's decks, the worst slide, and every layout in
    each of its forms and one form it doesn't have;
  - laid out and in four arrangements.

  It was written from the code before this change. Swapping which `take`
  feeds which field fails it, and so do a caption read as another kind, a
  citation moved within its step, a credit taken beside a picture, and a
  clip asked of the layout's picture rather than the held one.
- **A caller that holds a plan hands it on** rather than asking a getter
  for it again. A new getter that needs another getter's answer takes it
  as a parameter of an internal variant, and its public form asks in turn.
- **The next steps, if a budget ever needs them:** split `plan` by layout,
  and hoist `place`. Those shrink the two frames on the deepest path that
  this change didn't touch.

## Rejected

- **Boxing**, as 0100 rejected it.
- **Larger stacks.** Swift Testing's threads and the phone's sync threads
  can't be enlarged, and `revealPlan` runs outside the validator too: in
  the canvas, and in what a remote is sent.
- **Changing the public getters' signatures.** Both apps call them. The
  internal variants carry the handing down, and no caller outside core
  changes.
- **Splitting `plan` and hoisting `place` now.** 256 KB was reached
  without them, and each would move a few hundred lines of shared renderer
  code, which needs the iOS Release build in the loop, for bytes nothing
  needs yet.

# 0150. A flaky test is made deterministic or dropped

Status: Accepted, 2026-12-03. Process win 2 of the owner's process-wins plan
(kept outside the repositories, `Personal Repos/lamp-process-wins-plan.md`).
Held by the tests named below and by the `lamp-change-workflow` skill's
triage step.

## Context

At least six tests failed now and then in full runs and passed alone. Each
one made a full run ambiguous: a red run had to be read test by test to
tell a flake from a regression, and an implementer's habit became running
again until green. The owner's rule is "deterministic or drop".

## Decision

**A test that can fail without a change to the code is made deterministic,
or dropped with what it covered said.** A wait in a test is on an event the
code gives, never a sleep or a deadline. Where the code waits on a clock
itself, the test holds that clock (`PageReleaseReads.schedule`, a page's
held timers) or counts the work instead of timing it.

**Flake triage.** A test that fails in a full run is run alone five times
before it is treated as caused by the change, and the result is noted in
the commit or the report. Passing alone doesn't clear the change: a race it
brought may show only in a full run, so the base is run the same way
before the failure is called a flake (Codex, round 1).

What each one was, and what was done (none was dropped):

- Core `aLongChangedListIsFoundInTimeThatGrowsWithIt` compared two elapsed
  times, so a full run's load could fail it. `LampWritingReview.passages`
  now counts the UTF-16 units of every range it hands a search or a read
  (Codex, round 1: a count kept beside the search missed the old one put
  back), and the test,
  renamed `aLongChangedListIsFoundReadingItAFewTimesOver`, holds that to
  four times the text. With the quadratic search back, 1,000 items read
  12.8M units of a 12,890-unit text.
- Mac `textNotYetReportedIsDeliveredAsThePageIsLetGo`: the let-go's read is
  given up after `PageReleaseReads.patience`, two seconds of wall clock, and
  a read answered later brings nothing, rightly. The test now holds the
  give-ups and the page's timers, so only the read can bring the typing.
- Mac `aRefusalFromAPageLetGoDeliversNothing`: the typing's own report goes
  out 300 ms after it, and on a loaded machine reached the editor before
  the let-go and was delivered. The page's timers are held until after.
- Mac `StudioStillTests.aCancelledWritePublishesNothing` found a **real
  race**: `LampStudioStill.write` started its detached work before it
  looked at cancellation, and the work could place the still before the
  cancellation reached it. A write asked for by a cancelled task now never
  starts, and the test asserts it never began.
- Mac `SlideThumbnailPicturesTests` kept pictures in the strip's shared
  NSCache, which can let any picture go, and watched files on a 10 ms clock
  with sleeps and a 20 s deadline. Each test now has its own
  `SlideThumbnailPictures.Shelf`, which keeps everything, and the watch's
  single look (`look`) is tested one look at a time.
- Mac `aSeeThroughVideoGetsNoRange` and `aSeeThroughVideoIsSaidToBeLaidOnBlack`
  (-11800 under -12815): the tests' own `AVAssetWriter` helpers, in
  `LampVideoPreparationTests` and `LampVisuallyLosslessVideoTests`, did not
  take `LampVideoEncodeGate`, and the second suite is not serialized, so a
  full run wrote several videos at once beside Lamp's gated encodes. Both
  helpers now take the gate, held by `aTestVideoWaitsItsTurnAtTheEncoder`.
- Mac `aPageGivenLessTimeToGetReadyIsGivenUpOn` was checked and left alone:
  its only clocks are the half-second ceilings it tests, and a timeout at
  any of the three ready steps passes it.

## Consequences

- The encoder failure's cause is not proven. Proving it would take several
  encoders at once, which needs the owner's approval since the hardware
  encoder panicked the Mac on 2026-11-26. If the see-through tests fail
  again with every test encode gated, they move behind an opt-in variable,
  and retrying a refused session in production is the owner's call.
- Other tests in the review-marks suite also wait on reads that two
  seconds of patience can give up. Only this one was seen to fail. The same
  hold (`holdingGiveUps`) is there for the next.

## Rejected

- **Re-running until green**, or a retry trait: it hides a real race, as
  the still write's was.
- **A looser ratio of elapsed times** for the passage test: still a clock.
- **Production retries for the encoder**, without the owner.
- **The see-through tests behind an opt-in variable** now: it loses their
  coverage on every run for a cause not yet shown to be outside the tests.

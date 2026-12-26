# Tests known to fail for reasons outside the change

Run a failing test alone, on a quiet machine, before calling it a flake. A
name here doesn't prove that a new failure is the same one. Add a test with
what it does and why, and take it out once it is mended.

## Mac and core
- The rest shard losing its test process to signal 13. It always fails the
  run: `lampsuite` runs tests again, but never clears a process that died. Run
  the suite again
- `aBurstOfSavesSplitsTheWritingOnce` (a 400 ms sleep)
- `LampSlideMovingCanvasTests`: starts counting before the slide has finished
  appearing, on a very busy machine
- `proseRunsIndependentlyAndDocumentWritesPrecedeRenameEvenAfterRelease`
- `readingManyModulesDoesNotHoldADescriptorForEachForEver`
- `theWaitingDotsAreInViewAsAMessageIsPrepared`
- `LampVisuallyLosslessVideo.encode` can stall
- Under load: the WebGPU page tests, `aPageCannotOpenAPeerConnection`
- Under load (490 on minitail): `AgentChatSteeringTests`,
  `AgentChatAccessModelTests` and their neighbours, where they wait a set time
  for the stand-in agent's first sign of life. The cure is to wait for the
  signal without a time limit
- `TipTapReviewMarksPageTests` fails 30 times at line 378 on minitail, on
  unchanged main too. The page's height drops by 17 points as the editor's
  parts mount, the width of a scroll bar that is always shown. Judge it by a
  `--here` run until the tests set the scroll bar style themselves
- Under load, once each, on 2026-12-26: `theMessageAndItsDotsAreInViewOnceSent`;
  `theNoteThatKeepsATabIsBroughtIntoView` for "a shut column", which checks
  without waiting; `aSaveStillToBeRecordedFollowsTheRescuedWriting`, cause
  unknown. `lampsuite` runs such a failure again alone and names it in a
  `FLAKY` line
- Watch: `NotesAtCloseTests/theMeasuredNoteKeepsItsTab`, line 477

## iPhone and iPad
- `testEditorServesOnlyRegisteredPicturesFromUnclaimedDocuments`
- `StrongsIndexTests/testTheAppsIndexIsBuiltAtLaunchAndMakesASearchALookup` (0.2 s limit, under load)
- `NoteEditorPageTests/testAPageWhoseProcessEndsAnswersEveryRequestOnce` (10 s limit, under load: the page's process once took 11.9 s to launch)
- iPad: `testALinkToAnOpenWritingGoesBackToItAsItWasLeft`
- `testAnEntryOpenedFromTheReaderKeepsItsWayToTheList`: a rare 350 s stall; take a `sample` in its first minute
- Watch: `VerseListFocusTests/testOpeningAnotherNoteAsTheOpenOneIsDeleted`
  failed once, unexplained, before a18c0e06. A failure now is to be treated as
  real: keep the log, whose message says what state the editor was in

## Not the test at all
- "Critical process Lamp Bible crashed in (null)": XCTest matches crash reports by process name across the Mac, so it can be another simulator's app. Compare the pids.
- "TEST SUCCEEDED" with "Executed 0 tests" follows an XCTest timeout. Always read the count.
- Unit tests after screen tests on the same simulator fail at `UserModulesFixture.swift:30` until it is erased.
- Many tests failing with `settingsNotPersisted` ("The pending sync settings
  could not be saved."): macOS's settings process, `cfprefsd`, may have 256
  files open and refuses writes past that. Tests that each keep a settings
  domain on disk reach it by running at once, on a quiet machine too. Check
  over the run's minutes: `log show --start … --end … --predicate 'process ==
  "cfprefsd"'` says "Too many open files". The cure is `TemporaryDefaults(…,
  inMemory: true)` in a test that isn't about saving settings.
- A full disk on minitail fails `FinalConversionTests` as a group.
- Many web pages open at once overload the machine and fail tests that wait
  for a page. The Mac's tests leave pages open until their process ends, so
  they pile up over a long run: narrow the filter. Capping how many tests run
  at once (`SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=8`) doesn't help:
  231 were still open with it.

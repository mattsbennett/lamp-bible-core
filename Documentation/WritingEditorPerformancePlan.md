# Writing editor performance plan

Planned by Fable on 2026-11-28, against Mac `27e4599` / core `897da3f`.
The owner reported lag while scrolling and typing in a writing with many
review marks. It coincides with the "Refreshing Library…" overlay and
persists after every mark is cleared. Selecting a large span, around 7,000
words, is also slow. The owner agreed to a probe build on a copy of the
library, with one on-screen scroll test.

## What is already known

From the installed app's unified log, category `sync`, 10:10–11:58 on
2026-11-28:

- **The overlay comes from the two-minute folder probe.** "Listed folders
  changed outside a pass; syncing" fired 16 times in 1 h 48 m. Each firing
  ran a pass and then `model.refresh()`, about 50 s after typing stopped,
  which is when the writer reads back and scrolls.
- **Every pass logs "Deleted elsewhere but not here… 3 under Translations".**
  So `LampSyncFilePlan.remoteChanges` is never empty. The probe's damper,
  `listingActedOn`, compares the whole listing, and this Mac's own uploads
  change it, so the probe re-arms after every burst of writing. This is
  inferred and not yet confirmed.
- **Passes are close to continuous while writing.** There were 188 in that
  time. A pass takes 10–15 s, and the next starts about 6.5 s after it
  finishes.
- **The six-second local-work pass never refreshes the library.**
  `LibraryRootView` discards its result. A pass that brings a phone's change
  in while the Mac is writing therefore doesn't show it.

From the page, measured in WebKit on 2026-11-28 with a 7,854-word writing:

- Each selection change costs the page 0.25 ms.
- The format checks it reports, eight `isActive` calls, cost 0.4 ms over
  the whole document.
- The drawn caret measures only a collapsed caret, and the selection is
  WebKit's own.
- So the large-selection lag is not in Lamp's page code. What remains is
  WebKit painting the highlight, or the host. That needs an on-screen
  measurement.

## Order

0. **Measure.** Build a Release probe in a detached worktree, run against a
   copy of the library and a directory store with a delay added per request,
   never the NAS.
   - Take counters on the main thread and per process, the WebContent
     process included, plus run-loop stalls and body counts.
   - Run these scenarios:
     - S0, idle;
     - S1, typing;
     - S2, autosave;
     - S3, a pass with nothing to do;
     - S4, a refresh with nothing new;
     - S5, an on-screen scroll, on its own and with a pass or a refresh
       under it;
     - S6, an on-screen drag across 7,000 words, with Lamp's caret script and
       stylesheet and without them, against a plain WebKit page.
   - Add one line to the installed app saying why each pass started.
   - The thresholds that confirm or rule out each suspect are in Fable's
     report, kept with this plan's commit.
1. **R1.** A sync-driven refresh that finds nothing publishes nothing and
   shows no overlay.
2. **R2.** The folder probe remembers the work it acted on, not the whole
   listing. This touches the Lean model, and is gated on step 0 confirming
   the mechanism.
3. **R3.** `LibraryRootView` stops observing the sync controller.
4. **R4.** A pass says whether it changed the library, and every automatic
   pass refreshes only if it did.
5. These follow only where step 0 confirms their suspect:
   - **A1.** The gather's file walks move off the main actor.
   - **D1.** The workspace poll reads only when the folder changed.
   - **A2.** A local-work pass waits for the reading to settle.
   - **C1, B2, E1, E2, G**, as Fable describes them.

## Not doing

- Moving `LibrarySyncController` off the main actor, or reordering a pass.
- A digest keyed on dates.
- Longer polls, or a longer autosave delay.
- Splitting `DevotionalEditorView`.
- Touching the page before the WebContent figures exist.
- File events in place of the 700 ms poll.

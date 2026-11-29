# Writing page text hand-off plan

Planned by Fable on 2026-11-28, against Mac `572072b`, core `fc0956d` and
iOS `7c4b6fd`. The coordinator checked its code claims against main the
same day; all held. The owner approved building it the same day.
Decision record 0067. Built: items 1 to 5.

## Why

The writing chat links pass (`WritingChatLinksPlan.md`) went six Codex
rounds, and four of them found a defect in one place: how the Mac takes
the visual page's text as it leaves a document. Round 6 left one open.

That open defect: the writer types, pauses, types again, then switches.
`collectVisualEditorText` refuses the page's newer text because the
binding no longer equals `textBefore`. The older report changed the
binding, and it may have landed before the read, not only during it. The
newer text is lost.

## How the text travels today

The page holds the latest text while a document is edited visually. The
host's copy trails by a whole typing burst, because the page reports only
after a 300 ms pause (`scheduleContentUpdate`).

Four roads carry it, each with its own rules:

- **Report.** `receiveFromReadyPage` sets `lastKnownMarkdown` at once. The
  binding is written a main-queue turn later (`bindingUpdater`).
- **Read.** `getEditedContent` updates the coordinator. The host then
  writes the text itself, to a document it works out from the selection,
  if a string comparison with `textBefore` passes.
- **Push.** `updateNSView` sends the binding to the page whenever it
  differs from `lastKnownMarkdown`.
- **Release.** `detach()` reads nothing, and the pool's `giveBack` empties
  the page or tears it down.

The read is a second road for the same text. Both what it delivers to and
whether it delivers are worked out by the host from state the async answer
outlives. Each defect found was one more thing moving under that answer:
the selection, the coordinator held, and now the binding. Because release
reads nothing, nothing is safe unless every way out remembers to read
first.

More holes in the same hand-off, found by reading and checked against the
code:

- **F1. Close, quit and Done (⇧⌘E).** `flushPendingSaves` saves the binding
  and never asks the page, so typing since the last pause is lost.
- **F2. A read's answer can be dropped.** `getEditedContent` holds its
  coordinator weakly and answers nil once it is gone. A page torn down
  rather than pooled may never answer.
- **F3. The page is reverted.** After a refused read, if the page stays on
  screen (a mode switch, or a chat click on the same tab),
  `lastKnownMarkdown` already holds the newer text. The next `updateNSView`
  pushes the older binding back into the page.
- **F4. A stale report after a push.** The page's token changes only on its
  first load. A report sent before an in-place `setContent` and delivered
  after it is taken for an edit.
- **F5. A fourth reader.** `readPage` has its own rules, and skips entirely
  while companion documents are open.
- **F6. Selection set directly.** Two places set `selectedWorkspaceDocumentID`
  with no read first.

## Design: the coordinator owns the road end to end

No change to the page bundles. The phone's note editor already reads its
page as it lets go of it (`TipTapPage.detach`).

1. **One road.** Every text the page yields enters one coordinator method
   and leaves by one sink, the binding the page was made with. The texts are
   a report, a read's answer, and the read made as the page is let go.
   - The method applies the rule that a document only looked at is not
     rewritten, sets `hasEdits`, skips text equal to `lastKnownMarkdown`,
     and writes the sink in the same turn as `lastKnownMarkdown`.
   - The host never receives page text and never compares strings.
   - The binding is already per document: `activeTextBinding` captures the
     document by value, and `.id` gives each document its own page.
2. **A read is a flush.** `flush(then:)` replaces `getEditedContent`. The
   answer goes down the road, then `then` runs. The closure holds the
   coordinator strongly.
3. **Letting go reads.** `detach()` reads the page and empties it in one
   script, and the answer goes down the same road. A page the pool will not
   keep is read on its own and torn down in the completion. This is opt-in,
   by a `documentKey` on `TipTapEditorView`: the notes inspector's binding is
   not per note, so it stays as it is.
4. **A document's next page waits for its last page's text.** A small
   tracker counts the release reads owed per key, and `becomeReady()` waits
   while its key is owed. It then loads the binding as it stands, on a fresh
   history.
5. **A push closes the road until answered.** After any `setContent`,
   reports are dropped until that push's read-back returns.
6. **Host steps that use the text run after it is in.** One
   `afterPageText { }` flushes the page and waits on the writing's owed
   release reads.
   - It serves the mode switch, a chat place, closing a tab, the way out,
     and `readPage`.
   - A turn counter, moved by every navigation, lets only the latest
     intent's continuation run. This closes the A→C→A gap and the two-clicks
     case left in round 6.
   - A tab switch does not wait; it only sets the selection.

Deleted: `textBefore`, `getEditedContent`, `tipTapCoordinatorDocumentID`
(the coordinator carries its key), `clickedIn`, and `readPage`'s guards.

### Rejected

- **Sequence numbers from the page.** They would mean rebuilding both
  bundles to guard an order the transport already keeps, and they do not
  fix the open defect: the older report arrives in order. Kept as the
  fallback if the ordering pin below ever fails.
- **Making every switch wait on a read, and nothing else.** Safety would
  still rest on each way out remembering. A key can land between the
  answer and the detach, and a hung page could never be left.
- **Keeping a comparison, against the coordinator's last delivery.** It is
  still deciding where text came from by its contents, and it is wrong
  whenever two texts happen to match.
- **Sealing the page at the read** (`setMode('read')`). It drops keys WebKit
  still holds, and the page flickers.

## Order

1. **One road, and the flush** (Mac). Closes the open defect, F2 and F3.
   - In `TipTapEditorView`: the road method, called from the
     `contentChanged` case; `flush(then:)`, checking ready and loaded when
     asked, not when answered; `getEditedContent` deleted;
     `bindingUpdater` made synchronous.
   - In `DevotionalEditorView`: `collectVisualEditorText(then:)` becomes a
     guard, then `coordinator.flush { then?() }`. `switchEditorMode` changes
     `editorMode` in the continuation. `readPage` waits on the collect.
   - Tests, extending the serialized `TipTapReviewMarksPageTests`, whose
     private `editor()` helper needs widening:
     - `aReadReachesTheDocumentThoughAnOlderReportLandsFirst`, the open
       defect's order. One script posts a token-less `contentChanged`, then
       edits; `flush` is called in the same turn.
     - `aReadIsAnsweredThoughItsEditorIsLetGoOf`, failing on main.
     - `whatTheCoordinatorKnowsIsWhatItDelivered`, failing on main.
     - `aDocumentOnlyLookedAtIsNotDelivered`, with a `*` list.
     - `aReadWithNoPageAnswersAtOnce`.
2. **Letting go reads** (Mac). Closes F2's torn-down case.
   - 2a: `documentKey`, `currentText`, the tracker (in
     `LampBibleMacSupport`, registered in the Xcode project), the release
     script and the wait.
   - 2b: `selectWorkspaceDocument` drops its read, and
     `tipTapCoordinatorDocumentID` goes.
   - Tests: `textNotYetReportedIsDeliveredAsThePageIsLetGo` (failing on
     main), and the same with the spare slot taken;
     `aPageLetGoIsEmptiedInTheStepItIsRead`;
     `aPageOnlyLookedAtDeliversNothingAsItIsLetGo`;
     `aDocumentsNextPageWaitsForItsLastPagesText` (loaded once, and Undo
     changes nothing); `aKeylessEditorIsLetGoAsBefore`; pure tracker tests.
3. **A push closes the road** (Mac). Closes F4. Test:
   `aReportFromBeforeTheHostsTextIsNotTakenForAnEdit`, which posts the
   report and calls `setContent` in the same turn, failing on main.
4. **Host turns** (Mac). Closes F5 and F6.
   - `afterPageText` and the turn counter; every selection write through
     one function; `showChatPlace` and closing a tab run after the text is
     in.
   - Tests: pure counter tests for A→C→A, two clicks, and a tab chosen
     during a mode switch. The view wiring is checked by reading and by
     hand.
5. **The way out** (Mac). Closes F1.
   - `onDisappear` and the `LampPendingWrites` hook call `begin()`, then
     `afterPageText { flushPendingSaves(); end() }`.
   - Tests: a tracker and pending-writes test that quitting waits for an
     owed read. By hand: type a word, press ⇧⌘E within 300 ms, reopen.
6. **Record and docs.** A decision record, Proposed with item 1 and
   Accepted with item 5. 0062 to 0064 are taken and a peer has reserved up
   to 0066, so agree the number with peers when it is written. A README
   line, and the open item in `WritingChatLinksPlan.md` closed.

Optional pins, which pass today, in `tiptap-editor/webkit/check.swift`:

- A message posted before a script returns arrives before its answer.
- `getContent()` includes an edit whose report is still pending.

## To verify while building

- **WebKit delivers a page's messages and script answers in the order they
  were produced.** Main already relies on this, in the comment above
  `setContent`'s read-back.
- **A dead web process still completes its pending evaluations.** If it
  doesn't, a document whose page hung stays blank, because the wait in item
  4 of the design has no timeout. Settle this with evidence in 2a.
- **A binding write from a WebKit callback raises no SwiftUI warning.**

## Not covered

- **A key WebKit still holds when a read is answered.** No host protocol can
  order it. On a mode switch it arrives late by the road, unless Markdown
  typing has replaced it by then.
- **Host writes over an unreported burst.** Agent import, a disk reload of a
  document that looks clean, and ⌘S all act on the trailing copy.
  `afterPageText` is the cure, in another pass.
- **The notes inspector on a verse change.**

## Built

**Item 1** (Mac `52e8802`), then Codex round 1 against it. Fixed:

- A late read could overwrite a document the host replaced itself, such as
  a companion file reloaded from disk after the writer left its tab: the
  page was never given the new text, so its read looked current. A read is
  now delivered only while the document holds what the page last exchanged
  with it, or what the page is known to hold.
- A restore the page made, before the writer moved on, was skipped by the
  road's duplicate check, which compared against what the page was known to
  hold. It now compares against what the document holds.
- A click back to the visual view while the page's text was being read was
  ignored, and the switch to Markdown went ahead. The latest choice wins.
- The lost-typing test now asserts that the page's report did reach the
  host before the read's answer.

**Item 2.** The release read and the gate as planned, with two changes:

- The page is not emptied inside the read's script. The pool empties it as
  it takes it back, and a key pressed in between is lost either way, since
  the view has already gone. A test could not tell the two apart.
- The gate waits two seconds at most, so a web process that died with a
  read outstanding cannot leave a document blank.

Codex round 2, against item 2. Fixed:

- **P1, the last save could refuse its own copy.** On closing, the save began
  before the page's release read came back. The read then changed the
  writing mid-save, the save refused its older copy, and with the editor
  gone no later save came. The way out (item 5) now saves only once the
  page's text is in.
- **P1, a page's key changed under it.** Keys were built from the writing's
  ID, which changes as a writing loads, after its first page may already be
  made. Pages are now keyed by the editor itself, fixed while it lives.
- A page waiting on its document's last page reported ready before its
  text went in, so a formatting command sent then was lost. It reports
  ready once the text is in.
- A read that never answered stayed owed after the time limit, so every
  later visit to that document waited the full two seconds. Each read now
  has a token that expires.

**Item 3** as planned. **Items 4 and 5** as planned, with these changes:

- The navigation counter is moved by choosing a tab, by a chat link, by an
  agent deleting the open document and by a writing loading. The mode
  switch keeps its own record of the latest choice, so a tab chosen during
  a mode switch does not cancel the switch.
- Done reads the page before closing, while the document can still take the
  text. Quitting does the same, counted in `LampPendingWrites` from before
  the read. When the editor goes some other way (its window closed, another
  writing chosen), its last save waits on the page reads still owed.
- The counter has no test of its own; it is an integer moved in four
  places, checked by reading.

**Checked in the running app**, an isolated copy with a test-only hook that
typed into the page and at once did one of: switch tab, switch to
Markdown, Done, close the window, quit. Each time the text reached its own
document and was saved, and the other tab was untouched.

**Final review, round 1**, over items 1 to 5 together. Fixed in `35deadf`:

- **P1.** A switch to Markdown waited only on the page in front. A page of
  the same document still being let go landed after Markdown typing, and
  was refused. The switch now waits on every page's text.
- **P1.** A release read given up on still delivered when it answered,
  over the document's next page, which had loaded without it. It now
  delivers nothing, and its page is torn down.
- Closing a tab read the page in front before the pages being let go;
  now it reads them after.
- Done ran its close after its editor had gone another way.
- A read of the page in front had no deadline, so a hung page could hold
  Done, a save or quitting.

**Round 2.** Fixed in the next commit:

- **P1.** A page let go while the page in front was read was not waited
  on again before the step.
- **P1.** A read of the page in front given up on still delivered late.
- A page reloading while it waited dropped its queued text.
- An earlier surface request's read could satisfy a later one for the
  same mode.
- The writing's own page shared a key with a workspace file named
  `draft.md`.

Left:

- **A mode switch asked for on one tab applies after the writer picks
  another meanwhile.** The view mode is one setting for all tabs, so this
  keeps both of the writer's choices, and no text is lost.
- **Done can act on a writing chosen in the list** if its read answers in
  the moment between the list changing and the old editor's
  `onDisappear`. It needs a click on the list within that frame-long gap.
- **A release read that never answers** keeps its page and editor in memory
  until WebKit lets go of the completion. It needs a web process that
  neither answers nor dies; the page is torn down, and nothing waits on it
  after two seconds.

**Round 3.** Fixed in `36dd8d9`:

- **P1, as raised.** A tab closed between choosing another tab and SwiftUI
  taking the old page down: its release read was not owed yet, so the
  close went ahead unread. Those are two clicks, with SwiftUI's update
  between them, so it is not thought reachable by hand. A step waiting on
  the page's text now starts a turn later anyway, once such a page owes its
  read.
- A report from a page the host had not yet given its newer text, such as
  a report landing just after a Markdown keystroke, was taken over that
  text. Reports now face the same check as reads, and one repeating what a
  read already delivered is dropped.
- Choosing the tab already in front did not cancel a chat link waiting to
  go elsewhere.

**Round 4.** Fixed in `51e5b99`:

- **P1, introduced by round 3.** The duplicate check round 3 added dropped
  an Undo back to the text last delivered, so a restore the writer undid,
  or a note's edit undone after ⌘S, could be saved as it was before the
  Undo. Removed: the report guard already covers the case it was added for.
- A keystroke landing in the instant of a switch to Markdown could miss a
  quit that followed within 300 ms. The page is read when hidden behind the
  Markdown view too.
- A release read's timer held its finished page for two seconds.

**Round 5.** Not fixed; open. Each needs a read that stalls (a web
process that stops answering, or a slow load) and a second action inside
that window:

- **P1.** Switch writings with companion edits reported but not saved,
  while the old editor's release read stalls. Then reopen the same writing
  and save the same file. The old editor's deferred last save refuses the
  changed file, and its edits stay in a view that is gone. Before item 5,
  closing saved reported edits at once.
- **P1.** Quit while the page's read times out. If the page then resumes
  and reports during the final save, the save abandons its snapshot, and
  quitting may not wait for the save that would replace it.
- A media list synced mid-view makes an untouched companion file read back
  in another spelling, which a release read then saves as an edit.
- A formatting command sent while a returning page's load is still being
  read back is lost if the writer switches tabs at once.
- Closing the tab in front while a chat link waits can let the link choose
  where the editor lands.

Rounds 1 to 5 of this review each found a race in the same place: the
editor's way out now waits for the page instead of saving at once. That
is the class the workflow sends back to planning. One candidate is a
two-phase way out: save what is reported at once, as before item 5, then
save again once the page's text is in. That removes both P1s, but it
changes item 5's shape.

## Item 5, revised

Planned by Fable on 2026-11-28 after round 5, against Mac `51e5b99`. The
coordinator checked its claims the same day: `saveNow` gives way when the
writing moves on mid-save and counts on an autosave to follow, which never
comes on the way out; `saveAndWait` retries up to three times when
overtaken; quitting gives up after five seconds (`LampBibleMacApp`).

**Why the rounds didn't converge.** Item 5 as first planned made text
already in the document wait on the page. Every stall or late arrival then
put reported text at risk, and two facts make that unfixable by ordering:
`saveNow` gives up its snapshot when text lands mid-save, with no autosave
to follow on the way out; and a read can be given up on while the page
still reports later, so "all the text is in" can only be waited for, never
known.

**The rule: text already in a document never waits on a page.** Only typing
the page has not yet reported may wait, so anything the wait gets wrong
can cost at most that.

**The shape.** The quit hook and `onDisappear` each do two steps:

1. At once: `flushPendingSaves()`, as before item 5. Companion files are
   written in the call, and the writing's snapshot is taken in it.
2. Counted from before the wait: `begin()`, then once the page's text is in,
   `saveWhatArrived()`, then `end()`. `onDisappear` releases its hold after
   that, as now.

`saveWhatArrived()` waits while a save is in progress. Then, if the writing
is dirty and savable and there is no newer stored copy, it calls
`saveAndWait()`, which retries when overtaken. It checks `isDirty` after the
wait, so an identical second save makes no revision. Then it saves dirty
companion files and retries owed records.

**Rejected:**

- **Teaching `saveNow` to save the newer text.** Companion saves never reach
  it, so it doesn't help finding 1, and it changes a path every caller uses.
- **Recording both P1s as edges.** Both lose text that was already reported.

**Order:**

- **5a.** Pin that a closure can still write and read a view's `@State` once
  the view has gone, both by an `.id` change and by closing the window. If
  either fails, stop: the release read into a gone editor has no
  foundation.
- **5b.** The two steps, with the seam in `PendingWritesSupport.swift`. Tests:
  - what is reported is saved before the page is waited on;
  - quitting waits until what arrived is saved;
  - a save overtaken by arriving text is made again;
  - a save that fails is not repeated.

  Then, in the app copy with the page stalled, choosing another writing
  must save companion and Main Prose text within 200 ms.
- **5c.** Finding 3: the rule that a document only looked at is not
  rewritten compares in the page's own spelling, before
  `portableMarkdown(from:)`, so a media list changed mid-view cannot make an
  untouched file look edited. Older than this pass.
- **5d.** Finding 5: closing the tab in front moves the navigation counter.
- **5e.** Finding 4 is left. A formatting command and a tab switch would
  have to fall within one load's read-back, about a millisecond, on a page
  still hidden; that one command is lost, and no text.
- **5f.** Revise record 0067 while it is Proposed.

**Left after this:**

- Unreported typing in a companion file is lost if the page stalls and the
  same writing is reopened, and that file saved, within two seconds.
- A report landing after the last save and before the process exits.
- Two saves on a close, when the page brings text after the first.

### Building the revised item 5

5a passed: `StateAfterItsViewHasGoneTests` shows a closure can still write
and read a view's state after the view has gone, by an `.id` change or a
closed window. The rest was built by subagents in separate worktrees, each
slice reviewed by Codex as it came in:

- **5b and 5d**, the two-step way out and the counter on closing a tab.
- **5c**, the looked-at rule in the page's own spelling. Clean on review;
  on main as `c80ebde`.
- **5e**, finding 4 closed after all: a keyed page reports ready only once
  its text is read back.
- **The plan's "Not covered: host writes over an unreported burst"**: ⌘S and
  the reload of a clean document from disk now wait on the page's text.
  Agent import, and a turn's undo and restore, have the same gap but were
  left. Their import makes the turn's review marks and its text in one
  stretch, with nothing awaited between, and waiting there would break
  that. The safer shape is in the agent pane's poll: read the page before
  applying a take or an adopt, and let the existing "typed while the pass
  ran" path drop the outcome. That is another pass.

Review findings left, with their reasons:

- **A review mark retired by the way out's first save, and an empty
  Untitled draft created by it.** Both need an Undo within 300 ms of
  leaving, and both come from saving at once on the way out, which the
  editor did before item 5 too.
- **A queued turn's write recorded under the previous turn, and an Undo
  confirmed, while a disk reload waits on the page.** That wait normally
  lasts milliseconds.

### Revised item 5, built

On Mac main, `c80ebde` to `691925c`. Each slice had a Codex review as it
came in; each fix went back to the agent that wrote it, and each slice
closed with its last fix tested. An integration review over all of them
followed.

- **5b and 5d.** The way out in two steps (`LampPendingWrites.leave`), with
  the save's retry loop taken out as `saveUntilLanded`. Review fixes:
  companion files are saved before the writing's save is waited on; a
  conflict copy that fails meanwhile is kept again; an owed restore record
  is written once, as it is owed when written (`takeForWriting`).
- **5c.** Clean on review.
- **5e.** A keyed page reports ready once its text is read back. Review
  fixes: the selection the page reported as it loaded is replayed to the
  host's handler; "Mark as Reviewed" does nothing in the page view until
  its page is ready, instead of using the Markdown view's selection; and
  the find bar keeps Replace through a tab still loading.
- **⌘S and the disk reload.** Review fixes: a file from disk replaces the
  page in front only if the page still holds what was read, checked and
  replaced in one script (`replaceIfUnchanged`); a refusal from a page let
  go delivers nothing; and a refusal flags the conflict at once, before
  the typing arrives by the page's release read.

**Checked in a running app**, an isolated copy with a test-only hook, the
page stalled 3.5 s and another writing chosen. Before the fix (`ade37d7`)
the typed text reached disk about 2.1 s after the old editor went. After
it (`ea88333`), companion text landed 9–12 ms after, and Main Prose 434–458
ms after. A run with no stall took 706 ms, so that time is the save itself
in a loaded Debug build. The harness is in the session's scratchpad, not
in the repository.

**Integration review**, over all of the revised item 5 together. Fixed:

- **Round 1, P1.** A refused check-and-replace found the document not yet
  dirty when a tab switch let the page go, since the typing came after it
  by the page's release read. An autosave could then write that typing
  over the file's new text unasked. A refusal now flags the conflict at
  once.
- **Round 2, P1.** On quitting, a report landing while the second save was
  writing left the writing dirty after a save that landed. The way out now
  saves again while the writing is still dirty.
- **Round 2.** A page whose last read was given up on was compared with a
  missing or older read, so an untouched page could look typed into, and
  the conflict it flagged held back every later save. An untouched page is
  now compared with its text as loaded, and each read clears the old one as
  it starts.
- **Round 3.** A close of a hand-opened tab waits until text going to its
  page has its answer, since a read made meanwhile is dropped as out of
  date. Companion text that arrives while the writing is saving on the way
  out is saved too. A conflict copy first tried, and failing, during that
  save is tried once more. Find and Replace asked for while a tab loads
  opens in Replace.

The round 3 close was raised as a P1 and is dispositioned as unreachable
by hand: it needs a keystroke and a click on Close inside one script's round
trip. It was fixed anyway, being cheap.

- **Round 4, P1.** Done pressed while a disk change was refused left the
  writer's typing in a conflicted file, which the way out does not save
  over the disk's version. That predates this work, but it loses text. The
  way out now files a conflicted file's unsaved text in that file's
  history, as the writer's, the way a file the agent removed already did.
  Also: a retried conflict copy is waited for before the last companion
  save, and a close that waits on its page gives up and leaves the tab
  open.
- **Round 5, P1.** That history filing waited behind a running conflict
  copy, past quitting's five seconds. It now comes first, and again at the
  end. Also: a keep retried in either branch is waited for, and a close is
  bounded by time, two seconds, not by tries.
- **Round 6, P1.** With pages stalled, the filing still began only after the
  page reads. It now begins in the way out's first step, counted so
  quitting waits on it.

**The loop closed after round 6.** Rounds 3 to 6 each found the next timing
edge, and by round 6 every finding needed a web process that stops
answering, or a write that fails. These are the cases the record already
names as costing at most the typing a page had not reported. Another round
would only find the next such edge, so they are written down here instead.
The checks passed after the last fix.

**Left**, besides those listed under "Building the revised item 5":

- **Two disk changes to an open file while its page is stalled** through two
  read time-outs. The second replacement's push can then erase typing the
  first one's check would have kept.
- **A false conflict when a stalled page recovers only partly.** A read
  given up on is now compared with the text as loaded, so this needs a page
  that was typed into before it stalled.
- **A tab closed while its page is stalled.** Typing the page had not
  reported is lost if it recovers after the close's two seconds.
- **History compaction hiding a recovery entry.** An edit, its undo, and an
  external write within the compaction window can merge the filed text
  into an entry the history list hides.
- **Revision history that cannot be written.** A conflicted file's unsaved
  text is filed with errors ignored, so a read-only `.lamp/revisions`
  loses it with no word to the writer.
- **Typing during an undo or restore's own reconciler pass**, after its
  take-in, is still replaced, as it was before this work. Closing it means
  checking the live text again after the restore is already written and
  recorded, which needs a design of its own.
- **The agent pane's opening pass does not read the page.** It runs outside
  the job queue, where a keystroke's sync could land during a wait and put
  back an older marker.
- **Two windows on the same writing.** If a second window's agent pane opens
  before the first window's autosave, its opening pass replaces `draft.md`
  without filing the first window's synced text, and a restore in the first
  window then drops it. This is how the opening pass treats a writing open
  in two windows, older than this work. It needs a pane opened within the
  900 ms autosave window and a restore within the 400 ms poll.

### Agent import, undo and restore

Built after all, beyond the plan's items (Mac `ad9307d8`, `eb4d7014`, and the
take-in fix after them). The agent pane reads the editor's page before a
pass that would replace the writing (a take or an adopt) applies it. If the
writer typed, the existing "typed while the pass ran" path drops the
outcome, and its next pass files the draft in history. Undo and restore
read the page, and sync the live text to the workspace until it holds still,
before they take the writing; a sync that fails, or text that keeps moving,
stops the job and leaves the editor as it is. A dropped adopt keeps the
marker from before it and syncs the writer's text, filing the other
window's as it is replaced. The "marks, then text, with nothing awaited
between" stretch is untouched: every wait comes before it.

Reviewed by Codex as it came in, its findings fixed: a dropped adopt's
marker, typing during the take-in's sync (on the page as well as in the
editor), and a failed sync.

**Integration rounds 7 and 8, and a closing review** over everything
together. They fixed: the early history filing holding up the writing's
save; keeping edits, and a refused save, re-reading the page on the way
out; and the take-in's page re-read. Round 7's guard against a conflict
over identical words was removed in round 8, because it compared with the
host's provisional copy of the file and hid a conflict that was needed. The
closing review's remaining finding is the two-window issue above. It is
dispositioned as older than this work, so it does not reopen the loop.

**Closing review, second pass** (over Mac `ade37d7..578d52c5`). Two
findings, both dispositioned, so the loop closes here:

- **Two windows with their agent panes open on one writing** (raised as a
  P1). A poll queued in one window can adopt the other window's text over a
  sentence it had already read. This belongs to the two-window class
  recorded above: how two windows' agent panes share one workspace, older
  than this work, and needing a design of its own.
- **A keystroke within one script round trip of an agent import** (P2). It
  needs a key typed after the poll reads the page and before the import
  lands, a few milliseconds. The import replaces it. Closing that would mean
  the import going through the page's check-and-replace, inside the stretch
  where a turn's marks and text land together with nothing awaited between.
  That is the constraint that made agent import another pass to begin with.

The checks passed after the last fix: 637 related tests, and the Debug
build.

### One editor per writing

The owner chose this over redesigning how two windows share a writing's
workspace (Mac `10597bda`, `3832a5dd`, `de4745de`, `b0c14356`). An editor
opened on a writing that another editor already has brings that one
forward and closes itself, before it loads anything. A request to show the
assistant goes on to the editor that has the writing. The rule sits in the
registry every editor already joins (`OpenWritingEditors.claim`), checked as
an editor appears, by the requested writing's id once the library has it,
and again when an editor learns its id. Choosing the writing a window
already shows does nothing, so a new writing's own row, once listed, does
not close its window.

This prevents the two-window class listed under "Left" and in the closing
review: two editors on one writing no longer exist to race each other. A
new writing not yet saved has no id, and so no claim, until its first
save.


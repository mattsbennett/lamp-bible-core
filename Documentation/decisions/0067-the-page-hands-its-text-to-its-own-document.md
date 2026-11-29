# 0067. The writing page hands its text to its own document, by one road

Status: Accepted, 2026-11-29. Items 1 to 5 of `../PageTextHandOffPlan.md`,
item 5 as revised, are in the code. They are held by
`TipTapPageTextTests`, `TipTapReplaceIfUnchangedTests`,
`PageReleaseReadsTests`, `PendingWritesTests`, `StateAfterItsViewHasGoneTests`
and `WorkspaceDiskChangeTests`, and by a check in a running app copy with
the page stalled.

## Context

The Mac's visual editor is a TipTap page that reports typing only after a
300 ms pause. Leaving a document, the host read the page itself
(`getEditedContent`), worked out which document the answer was for from
the selection, and took it only if its own copy hadn't moved since it
asked. Four Codex rounds of the writing chat links pass found a defect in
that hand-off: the selection moved, then the coordinator held, then the
host's copy. The last one lost typing: a report of earlier typing landing
during the read made the host refuse the newer text. Where the page stayed
on screen, the older copy then went back into the page.

## Decision

- **One road.** A report and a read's answer both go through one
  coordinator method to one sink, the binding the page was made with, in
  the turn the coordinator learns the text. The host never takes page text
  any other way. The rule that a document only looked at is not rewritten
  lives on that road.
- **A read is a flush.** `flush(then:)` delivers down the road, then runs
  the step waiting on it. It holds the coordinator until it is answered or
  given up on, after two seconds. A read given up on, or answered after
  newer text went to the page, delivers nothing.
- **Nothing lands on text the host put there itself.** A read or a report
  is delivered only while the document holds what the page last exchanged
  with it, or what the page is known to hold. A file changed on disk and
  adopted after the page was let go, or a keystroke in the Markdown view
  not yet given to the page, is not overwritten. The road's own duplicate
  check is against what the document holds, so a restore the page made,
  which the document never took, still reaches it, and so does an Undo
  back to text delivered before.
- **A push closes the road until answered.** After the host gives the page
  text, reports are dropped until that text's read-back: they are about the
  text it replaced.
- **Letting go reads.** An editor that gives each document its own page
  (`documentKey`) reads the page as it lets it go, down the same road. The
  document's next page waits for that read (`PageReleaseReads`), at most
  two seconds, then loads the document's text once, on a fresh history,
  and only then reports ready. A read given up on is owed no more, and its
  page is torn down. The tab switch reads nothing itself.
- **A file from disk replaces the page in front only if the page still holds
  what was read**, checked and replaced in one script. Refused, the page
  keeps its typing, and the file's text is held beside it as a conflict.
  ⌘S, and the reload of a document that looks clean, run once the page's
  text is in.
- **A keyed page reports ready only once its text is read back**, so no
  command can go to a page whose text is still going in.
- **Steps that use the text wait for it.** A mode switch, a chat link's
  place, closing a tab, the editor's own reads and Done run once the page's
  text is in, the pages being let go first and the page in front last. A
  navigation moves a counter, so only the latest click's step runs.
- **The way out: text already in a document never waits on a page.** Closing
  and quitting save what is reported at once, then, once the page's text is
  in, save again what it brought, with the save that tries again when
  overtaken. Only typing the page has not yet reported ever waits.

## Rejected

- **Sequence numbers on the page's messages.** The older report arrives in
  order; numbering it would not have saved the newer text. It would have
  cost a rebuild of both bundles. Kept as the fallback should the ordering
  WebKit keeps ever fail.
- **A comparison against the coordinator's last delivery, to drop
  duplicates.** Tried in round 3 of the final review: it dropped an Undo
  back to the text last delivered, so a restore the writer undid could be
  saved. Removed in round 4.
- **Making every switch wait on a read, and nothing else.** Safety would rest
  on every way out remembering, and a hung page could never be left.
- **One last save, after the page's text.** The first shape of the way out.
  Each of five review rounds found a race in it, because it made text
  already reported wait on the page: a save gives up its copy when text
  lands mid-save and counts on an autosave that never comes on the way out,
  and a page can report after its read was given up on. Quitting gives up
  after five seconds, and a stalled page could spend four of them before the
  first save began.
- **Teaching the save to keep the newer text instead of giving up.**
  Companion files never reach that save, and it changes a path every caller
  uses.

## Consequences

- WebKit delivers a page's messages before the answer to a script that ran
  after them. The test for the lost typing depends on it, and fails if a
  comparison is brought back.
- A closure a view handed out can still write and read the view's state
  after the view has gone, by an `.id` change or a closed window. The
  release read and the way out depend on it, and
  `StateAfterItsViewHasGoneTests` holds it.
- A web process that stops answering costs at most two seconds per wait,
  and what it never answers is lost: typing it had not reported.

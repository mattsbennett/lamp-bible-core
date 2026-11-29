# 0067. The writing page hands its text to its own document, by one road

Status: Proposed, 2026-11-28. Items 1 and 2 of `../PageTextHandOffPlan.md`
are in: the one road, the flush, and the page read as it is let go, held
by `TipTapPageTextTests` and `PageReleaseReadsTests`. Items 3 to 5 are not
built.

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
  any other way and never compares it with what it holds. The rule that a
  document only looked at is not rewritten lives on that road.
- **A read is a flush.** `flush(then:)` delivers down the road, then runs
  the step waiting on it. It holds the coordinator until it is answered.
  A read answered after newer text went to the page is not delivered.
- **A late read never lands on text the host put there itself.** A read is
  delivered only while the document holds what the page last exchanged
  with it, or what the page is known to hold. A file changed on disk and
  adopted after the page was let go is not overwritten by that page's
  answer. The road's own duplicate check is against what the document
  holds, so a restore the page made, which the document never took, still
  reaches it.
- **Letting go reads.** An editor that gives each document its own page
  (`documentKey`) reads the page as it lets it go, down the same road. The
  document's next page waits for that read (`PageReleaseReads`), at most
  two seconds, then loads the document's text once, on a fresh history.
  The tab switch reads nothing itself.
- **Steps that use the text wait for it.** The mode switch changes surface
  in the flush's continuation, so the Markdown view never shows text the
  page's last words could overwrite.
- To come, by the plan: a push closing the road until answered, host steps
  run only for the latest intent, and the way out reading the page.

## Rejected

- **Sequence numbers on the page's messages.** The older report arrives in
  order; numbering it would not have saved the newer text. It would have
  cost a rebuild of both bundles. Kept as the fallback should the ordering
  WebKit keeps ever fail.
- **A comparison against the coordinator's last delivery.** It still judges
  where text came from by its contents, and is wrong whenever two texts
  match.
- **Making every switch wait on a read, and nothing else.** Safety would rest
  on every way out remembering, and a hung page could never be left.

## Consequences

- The two-second wait is for a web process that died with a read
  outstanding. Whether WebKit always answers such a read was not settled;
  the wait makes it not matter, at the cost of a late answer then arriving
  as an edit.

- WebKit delivers a page's messages before the answer to a script that ran
  after them. The test for the lost typing depends on it, and fails if a
  comparison is brought back.

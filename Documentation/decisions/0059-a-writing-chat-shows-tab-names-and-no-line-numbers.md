# 0059. A writing chat shows tab names and no line numbers

Status: Accepted, 2026-11-28. Core's `LampWritingChatLink.label`, the Mac's
`WritingChatDocuments.relabel` and the phone's `AgentRemotePanel.reply`.
Held by `LampWritingChatLinkTests`, `WritingChatLinkSupportTests` and
`testAMacFileLinkIsDrawnAsTheMacDrawsItAndOpensNothing`.
`../WritingChatLinksPlan.md`.

## Context

The writer sees `draft.md` as "Main Prose" and the other documents by their
tab names, and the editor shows no line numbers. Replies said "draft.md",
"L36" and "lines 134–136" all the same.

## Decision

- **Labels are redrawn as a reply is drawn**, by one core rule both apps
  use. The transcript keeps what the agent wrote.
  - A label that is exactly a document's file name becomes its tab name:
    "Main Prose" for `draft.md`, as the owner chose.
  - A label that only cites a line ("L36", "L134–136", "line 36") becomes ¶,
    with "Show in Main Prose" as its tooltip. The owner accepted that it is
    a small target.
  - A label that says more ("L36 of the outline", "the legend") is left as
    written.
  - A code span that is exactly a tab's file name is drawn as the tab and
    linked to it, for the agents that write `draft.md` as code.
- **Tab names are core's** (`LampWorkspaceDocumentTitle`, moved from the
  Mac), so the phone names a document as the Mac's tab does.
- **The agent is told** that the writer sees tab names and no line numbers,
  and to link a passage's opening words instead. Only this can reach the
  unlinked "line 36" agents also write.

## Rejected

- **A label of the line's own words.** It needs the document at draw time,
  changes as the document changes, and moves the reply's words when it
  finishes, which the reply view exists to prevent.
- **Only steering the agent.** Old replies and agents that ignore it would
  still show file names and line numbers.

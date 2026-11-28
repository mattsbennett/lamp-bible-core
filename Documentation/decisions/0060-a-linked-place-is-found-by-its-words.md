# 0060. A linked place is found by its words

Status: Accepted, 2026-11-28. Core's `LampWritingChatLink.place(words:lines:in:)`,
the page's `editorAPI.revealMarked` (iOS 2366a16), and the Mac's
`TipTapEditorCoordinator.reveal` and Markdown reveal.
`../WritingChatLinksPlan.md`.

## Context

A line number goes stale as soon as the writer types. A reply about line 36
was written about the document as it was then.

## Decision

- **The link's words first, at the copy nearest the cited line.** Quotes,
  emphasis marks and a trailing ellipsis are ignored when matching. Failing
  that, the cited line as the text now stands; failing both, the tab alone.
- **Shown as a caret and a flash, never a selection**, which the first
  keystroke would replace.
  - In the Markdown view: the body's reveal token and a find indicator.
  - In the page view: the place is marked as review marks are
    (`LampWritingReview.markedMarkdown(_:ranges:)`) and handed to
    `revealMarked`. It places the caret through `placeByTrace`, with no
    history step and no change to the text, and flashes the place over the
    page.
- **A place asked just after a tab switch waits** in the coordinator until
  the page holds that document's text, for at most two loads.
- **The page bundle is built from a clean `npm ci`.** The Mac's copy keeps
  its own stylesheet, as before.

## Consequences

- A line-only link in a reply older than the steering finds the line as it
  is now, which may have moved. Finding the line's words through that
  turn's own edit (`afterMarkdown`) was planned and is not built.
- A loosely quoted label can land on another copy of the same words; the
  flash shows where it went.

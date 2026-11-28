# 0058. A writing chat's links to its documents open in the editor

Status: Accepted, 2026-11-28. The Mac's `WritingChatDocuments.place(linkedBy:)`
and `DevotionalEditorView.showChatPlace`, held by `WritingChatLinkSupportTests`.
`../WritingChatLinksPlan.md`.

## Context

Agents link the writing's files in their replies: Antigravity writes
`[draft.md](file:///…/draft.md#L36)` and `[L36](…#L36)`. Every such link opened
Finder. `AgentChatFileLink` shows any text file there on purpose, because the
agent controls what a link points at. A scheme-less `draft.md` did nothing.

## Decision

- **A link to one of the writing's open tabs opens that tab.** It shows the
  place in the page or the Markdown view (0060).
- **Matched by path alone.** It is the workspace's path, then a relative
  path that is one of the editor's tabs; a relative link is read within the
  workspace and never above it. Nothing on disk is looked at, so a swapped
  file or a link changes nothing. A click opens nothing outside Lamp: it
  switches to a tab whose text the editor already loaded by its own route.
- **Everything else is unchanged.** Sources in `context/`, another writing's
  files, and paths outside the workspace all take `AgentChatFileLink` as
  before, as does a workspace file that is not a tab.
- **The chat's replies are handed what they need** through the environment:
  the writing's documents as an equatable value, and the opener as one
  stable object. A closure would differ on every update and lay out every
  reply again on each keystroke.
- **On the phone, these links open nothing.** It holds no workspace. A
  writing document's link is drawn as on the Mac (0059) and kept as an inert
  marker; any other Mac path is no link at all, so neither a tap nor a
  preview reaches the Mac's folders.

## Rejected

- **Opening the file with macOS.** That is the route `AgentChatFileLink`
  refuses for text, for good reason.
- **Matching by the file on disk.** The agent can make a link or swap a
  file between the look and the click.
- **Opening the writing's files sheet on the phone.** Left for later: the
  passage could not be shown there yet, and the sheet's presentation from
  the chat panel was not checked.

# 0092. A closed writing tab is a file still watched, and ⌘W closes the tab in front

Status: Accepted, 2026-11-29. Items 2, 3, 5 and 6 of `../WritingTabsPlan.md`.
Held by `WritingWorkspaceTabsTests`. ⌘W is built but not yet checked in a
running app: that its Close Tab item takes the shortcut ahead of the system's
Close needs the editor window frontmost and focused, which a copy driven in
the background never is. Owed: a hand check by the owner.

## Context

Every companion file in a writing's workspace was a tab, put back by the
editor's 700 ms look at the workspace, so only a file opened by hand could be
closed, and Main Prose never. The only ways to open a file were a Finder panel
and Reveal in Finder. The owner asked to close tabs, for a menu listing the
writing's files, and, answering how ⌘W should behave, for it to close tabs.

## Decision

- **Hidden, not dropped.** A closed tab's document stays among those the
  editor looks at; only the rank leaves it out (`WritingWorkspaceTabs.shown`).
  What an assistant writes into it is still recorded, so an undo of the turn
  still refuses over it (`DevotionalAgentDraftReconciler.undo` finds those
  records), still marked for review, still saved, and a late release read
  still lands in it. A document unsaved, in conflict or in error is shown
  though closed.
- **Remembered per writing on this Mac**, in the defaults
  (`WritingClosedTabs`), not synced: a tab is how this Mac shows a file. A
  closed file whose file goes, with nothing unsaved, is dropped and forgotten;
  not when the whole workspace is missing.
- **Main Prose closes like a tab** while another is shown, and is not
  remembered: its tab is shown whenever a writing opens. A writing opened
  afresh opens on its prose; an editor put back in a window that left it
  comes back on the tab it was left on, if that file is still listed and
  open (amended 2027-01-01, lamp-bible-macos#24). An assistant draft into
  the writing shows its tab again; a closed companion the assistant changes
  stays closed, marked "changed" in the files menu (owner, 2026-11-29).
- **Closing saves, with no question.** A companion saves itself after 900 ms
  anyway and there is no "don't save" in the editor. If the save finds a
  conflict or fails, the tab stays and says why.
- **Closing lands on the neighbour**, right then left
  (`WritingWorkspaceTabs.landing`), and so does taking a removal.
- **One files menu**, shared by the tab bar and the toolbar's Workspace menu:
  every file by its tab's name, closed ones included, then New Markdown File…,
  Move to Trash… for the tab in front, Open Other File… and Reveal Workspace
  in Finder. Choosing a file opens its tab; so does anything that brings it to
  the front, a chat link included.
- **⌘W closes the tab in front while more than one is shown**, by a Close Tab
  item published from the editor (`writingCloseTab`) ahead of the system's
  Close. With one tab left none is published, so ⌘W closes the window: the
  editor never shows nothing (owner, 2026-11-29).

## Rejected

- **Dropping a closed file from the look.** An assistant's change to it would
  leave no record, so an undo of the turn would put the draft back and leave
  that file changed; no marks would be made either.
- **Save / Don't Save / Cancel on closing.** There is no unsaved state the
  writer could choose to keep only in memory.
- **An empty editor after the last tab.** Find, history, media inserts, chat
  links and assistant drafts all assume a document in front; each would need
  guarding for a state whose only moves are reopening a file or closing the
  window. Safari closes the window with its last tab too.
- **Syncing the closed set**, or keeping it in the workspace, whose files are
  the library's to sync.

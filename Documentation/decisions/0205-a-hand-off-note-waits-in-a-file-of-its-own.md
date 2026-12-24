# 0205. A hand-off note waits in a file of its own

When an agent asks Lamp to open a writing, it may leave a **Hand-off note**
for that writing's chat (the owner's choice, 2026-12-22). The note doesn't go
into the writing's transcript when it is left. It waits in a file of its own
in Application Support, outside the library, one per writing. The chat that
sends the reader's next message from the Mac writes it into its own
transcript, in that turn's first save, and the file goes once that turn has
replied.

A writing has one transcript per provider, and nobody knows which the next
message goes to. Starting a writing from a reader chat copies its
conversation only into a transcript that holds nothing, so a note written
there first would stop the start. And sync merges transcripts off the main
actor: a chat that is open merges its own copy at its next save, but a writer
from outside has none, so its event can be lost. Waiting outside, the note
gives no transcript a second writer. Once sent, its text is in a transcript
that syncs, under an event kind that can't be recalled.

## Considered options

- **Write the note straight into the writing's transcript**, or into every
  provider's. It breaks the start from a reader chat, and sync can lose it.
- **Keep it in the open request.** Launch empties those, and a note waits
  until the reader writes there, across a relaunch.
- **Give the note to a Terminal session** in that writing. Nothing there shows
  it first with a way not to send it, a running session could only have it
  typed in, and a Terminal's turns reach the transcript through its capture,
  so the note would go unrecorded or need a second writer. While the pane
  shows the Terminal, its header says a note waits and offers Show Chat
  instead.
- **Show the writing's chat when Lamp opens it for the note.** An agent's
  argument would choose the person's interface and could cover a running
  Terminal, and opening the writing by hand, from the asking line or after
  a relaunch would still show the Terminal.

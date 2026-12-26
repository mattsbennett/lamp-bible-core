# 0213. The Mac chat's place is a state, with one writer

After Send the Mac's chat could show nothing, and when a reply finished it
could stand part-way through it. The list it was drawn in was lazy, so its
height was a guess for every row not yet drawn; four things moved the view,
each on its own clock; and nothing recorded whether the reader was following
the chat, so "has not arrived" and "has scrolled up" looked the same.

Lamp now draws its own list. `LampChatScrollView` holds the conversation's last
rows, all of them laid out, in one hosting view inside an AppKit scroll view,
and builds more as the reader nears the top. `ChatEndFollower` keeps what the
reader is doing: following the chat, keeping to a long reply's end, or holding
a row. Only the scroll view's own layout pass moves the view, from that state
and the measured rows. Rows that come or go above what is on screen move the
list inside the view instead: an animated Page Up or a trackpad's momentum goes
on writing the places it set out with, and would undo a move of the view.

Following means the chat's end or the top of the newest reply, whichever comes
first going down. A reply longer than the pane is read from its first line, so
it stays there while the rest fills in and as the turn ends (the owner's
choice, 2026-12-25).

A reader's move is judged step by step, by its direction and never by the
device. A step down that comes within 24 points of the end, or back to where
they last had it, is at the end. A step up that lands above there leaves it,
however small, or the next words to arrive would undo a wheel's notch. Words
that arrive during a scroll take the end away from the reader, and never the
reader from the end.

Only one thing is judged as a scroll rests: a scroll that came down to the end
is still at it after drifting up by 24 points or less, since fingers drift as
they lift. We first judged each scroll whole, from where it began to where it
rested. That took a copy of the place and the list it began with, and each copy
was out of date by the time it was used.

A message the person sends brings them to the end from anywhere, whatever is
left of a scroll. A turn they didn't just send, whether its message waited
or came from the phone, takes along only a reader who had the end in view.
Someone stopped at a long reply's first line is following too, but is still
reading it, and stays there.

## Considered options

- **A keeper on SwiftyChat's scroll view.** We did this, in four steps, and
  dropped it. It could bring the view back from past the end, but not forward
  to it, and it needed the ending row drawn to know where the end was.
- **SwiftUI's `ScrollView` over a lazy stack, with `ScrollPosition`.** The same
  guessed heights.
- **SwiftUI's `ScrollView` over rows that are all laid out.** The end is known,
  but SwiftUI still owns the offset, and moves it only while a display is awake.
- **`NSTableView`, a hosting view for each row.** A table adjusts its own scroll
  as rows change height, which is a second writer.
- **Every row built at once.** Exact, and slow to open a long conversation.

## Consequences

- A cell reads its environment from a hosting view of its own, so whatever it
  needs of the pane's is handed on by name in `LampChatScroll`.
- A finished reply keeps the row it arrived in, though its message has an id of
  its own: a new row would lose the place of a reader part-way up it.

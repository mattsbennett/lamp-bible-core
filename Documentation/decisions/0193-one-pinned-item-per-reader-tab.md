# 0193. Each reader tab keeps one pinned item

The reader needs to keep a place open while moving through a passage.
`LampStudyPane` keeps one pinned item alongside the tools that follow the
verse or a tapped word. The phone can save the pane directly.
On the Mac, `LampReaderTabSidebar` holds it for each tab. Back and Recent
let the reader change places without choosing where a new item will land.

Back retraces links and pin choices in one tab. Recent lets the reader
reopen a place from another tab, even after closing that tab. `LampRecentPins`
keeps the 12 most recent distinct pins, newest first, under one local
`UserDefaults` key in the app's suite. Like search history, Recent stays
on the device.

## Considered options

Free tabs or a second pin would keep more places to hand at once, but every
link would need a target. With one pin, a link inside it leaves a Back step.
A link in a tool opens a peek so a lookup leaves the pin alone. Pin Beside
Reader names what it replaces, and Back undoes the choice.

Putting Chat among the tools would save a tap on the phone, but a conversation
doesn't follow the verse. The current reader chat for this passage covers
the pane and gives back the tool or pinned item when closed. Writing chats
stay with their writing.

Folding Lexicon into Verse would save space at the cost of direct access
to the tapped word. Opening a Bible dictionary in Lexicon would displace
the entry for that word. Lexicon stays a tool of its own, for lexicons alone.
A matching headword offers a peek into the Bible dictionaries, keeping
the article out of every reader tool.

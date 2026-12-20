# 0192. The iPhone opens the Library as a sheet

The owner wants the reader’s controls to disappear on a tap, leaving only
the title capsule. The iPhone has no tab bar. Today opens the Library as
a sheet so the list can grow without taking space from the passage.
Books, Writing and Decks cost an extra tap unless the reader keeps them in
Continue.

## Considered options

A native `TabView` would put a standing bar under the reader’s own row of
tools, and iOS gives no way to hide it in one view. A Library pushed onto
Today’s stack would keep the places a swipe away, but it would take the
place of Today and add a step to Back each time; the sheet comes down over
whatever is showing and leaves the path alone.

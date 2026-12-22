# 0209. The iPhone's Library is a view beneath Lamp's own bar

The owner wants the reader's controls to disappear on a tap, leaving only
the title capsule, and a way back that passes through where they came from.
Lamp draws its own bottom bar: Today, Library and Settings are places it
selects, Read and Search are things it opens. The bar stays off the reader
and every page above those three. Back goes one level at a time, from a book
to Books and then to the Library.

## Considered options

A native `TabView` gives no way to hide its bar in one view. The Library as a
sheet kept whatever was beneath it, but closing it on a choice left Back
leading to Today, not to the list the book was chosen from.

## Consequences

Choosing the Library from Back's menu leaves the reader, a reading plan's
place in it included; Read returns to the last verse.

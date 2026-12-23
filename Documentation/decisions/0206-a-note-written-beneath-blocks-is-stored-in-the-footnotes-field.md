# 0206. A note written beneath blocks is stored in the Footnotes field

A writing kept as blocks has no block for a footnote's definition. The
iPhone reads its notes from the Footnotes field. The Mac's page writes a new
note beneath the prose, as `[^1]: …`, and the block parser passed over that
line, so the note was in nothing the Mac stored.

So when the Mac stores such a writing, core takes each definition out of the
prose and adds it to the end of the field, starting in the first column, the
only place the iPhone's reader looks. The open editor isn't changed: the note
stays on the page until the writing is closed, and is in the field when it is
next opened. The field stored is worked out afresh from the page and the
editor's own field at every save, so a save repeated changes nothing.

Both apps show one note for a label, and the iPhone writes back only the
notes it read. A note whose label the field has given to other words takes
the lowest unused number instead, and its markers follow.

## Considered options

- **Keep the definition as a paragraph in the blocks.** This is the smallest
  change, and both apps would show it. But a Mac build from before this one
  drops that paragraph at its next edit, and leaves the field alone.
- **Store the writing as Markdown once it has such a note.** It would drop
  what blocks hold and Markdown doesn't: section details, and fields a newer
  app wrote.
- **Move the note in the open editor too.** The text and the field would
  change as the writer typed, and the page, the review marks and the
  assistant's draft would each see an edit nobody made.

# 0222. A shared writing is the phone's file, and opening one makes a copy

The Mac exports a writing, and opens one, as the file the phone's Share Writing
File makes: JSON, or a zip of that JSON and its pictures and recordings, named
`.lamp`. Released phones already write and read it, so its shape can't change
without them. `LampWritingShareFile` is the one reader and writer. It writes the
JSON on one line: phones up to 2.0.0 take indented JSON, their own included, for a
damaged module.

Opening a file always adds a new writing to My Writing, with an ID of its own and
dated now, as the phone does. The file's ID may belong to a writing the person
has since edited, one installed in a module, or one they deleted, and a file from
someone else has no say over any of them. So opening the same file twice gives
two writings.

A file never names a picture or recording it doesn't carry, and neither does the
writing made from one: the link becomes its caption, and the person is told how
many were left out. A link that leads nowhere would keep the writing from syncing
(0210).

What a file carries is what the Markdown parser takes for a picture or a recording
in the writing. That is what the readers show, except where one picture is written
inside another's caption, or a code example in a footnote runs over two lines.

## Considered options

- **The compiled module the Mac exported before.** Rejected: a module can't carry
  a writing's pictures or recordings, so they were dropped, and opening one adds a
  read-only module instead of a writing.
- **Merging by ID, the later date winning.** Rejected: a file could then replace
  the person's own words, or bring back a writing they deleted, on the strength of
  a date anyone can write into it.

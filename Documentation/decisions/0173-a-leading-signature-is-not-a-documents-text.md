# 0173. A leading signature is not a document's text, and a text that starts with U+FEFF is written behind one

The phone counted a signed document's first U+FEFF as a unit of text and
the Mac skipped it, so the same file gave review marks different digests
and offsets. Both editors consume exactly one UTF-8 signature. Writing a
literal first U+FEFF behind a signature lets the writer reopen every word
as typed and lets an unchanged document keep its exact bytes.

## Considered options

Counting every byte as text on both devices would change the Mac's reading
of existing files and move its review hints. The Mac had refused a leading
U+FEFF in unsigned files to avoid losing it on reopening, which left even
a valid paste unsavable. Converting other encodings would risk rewriting
bytes the writer never edited.

## Consequences

A file can gain a signature. It keeps it even if the writer removes the
literal mark. A file outside strict UTF-8 or containing NUL stays in the
document list, syncs and can be deleted, but cannot be edited.

Older phones read two leading marks as two U+FEFF characters and can
drop a signature on an edit. Across those phones and the new editors,
review marks on signed files rely on matching words and context. A
repeated passage can go unmarked and a carry can be inexact. After an
upgrade a mark near the start can stay hidden until it is anchored again.
Its record survives.

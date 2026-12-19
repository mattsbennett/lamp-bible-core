# 0190. A writing keeps footnotes it defines in the body only once

The phone can send a second copy of a writing’s footnotes in a field of
its own. Counting that field as an edit put identical writings aside for
a choice. Lamp leaves the body and the writing’s save time alone.

Matching fields agree even when the texts differ. Otherwise Lamp compares
each field with its own plain text, ignoring blocks, and counts a repeat
as empty. When saving, Lamp keeps the field with real blocks and clears
a repeat without them. An export’s one paragraph around the body counts
as no blocks. When Lamp fills in missing blocks it takes their field too,
and a plain copy saved over stored blocks keeps the field they read.

Markdown definitions must match in order, label and words, byte for byte.
Reading the phone’s array has already lost the labels, so for flattened
text the same words in order, joined by a blank line, suffice. Repeated
labels in the body leave the field intact.

Until a device updates, an older build can offer the same pair for a
choice each time another device republishes the writing. Nothing is lost.

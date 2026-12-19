# 0190. A writing keeps footnotes it defines in the body only once

The phone can send a second copy of a writing’s footnotes in a field of
its own. Counting that field as an edit put identical writings aside for
a choice. Lamp compares and saves a repeat as an empty field, leaving
the body and the writing’s save time alone.

Markdown definitions must match in order, label and words, byte for byte.
Reading the phone’s array has already lost the labels, so for flattened
text the same words in order, joined by a blank line, suffice. Repeated
labels in the body or a structured body leave the field intact.

Until a device updates, an older build can offer the same pair for a
choice each time another device republishes the writing. Nothing is lost.

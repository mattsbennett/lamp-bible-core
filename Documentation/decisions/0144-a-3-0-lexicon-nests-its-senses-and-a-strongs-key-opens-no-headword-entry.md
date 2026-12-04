# 0144. A 3.0 lexicon nests its senses, and a Strong's key opens no headword entry

BDB's source prints an outline, numbered points with lettered points under
them, which a 2.x lexicon's flat list of senses could only flatten; and Bible
dictionaries keyed by headword shared one exact-key lookup with the Strong's
lexicons, so an article keyed `G26` answered a Strong's lookup. The owner chose
(2026-12-03) to carry the outline in the lexicon itself: a 3.0 sense holds the
senses printed under it and the mark it is printed with (`label`), each sense
only its own level's text and links, at most eight levels deep. The builder
makes no summaries and no copy for an older reader, and a summary or a popover
reads the top-level senses. A 3.0 lexicon is read whole against a closed schema
or refused, and any later version 3 is refused, so what it adds is never lost.
Its annotations' offsets count code points, as a verse's do. A key that reads
as a Strong's number never opens an entry in a dictionary whose key type is
`headword`; any other key does.

## Considered options

- **A new module kind for article dictionaries**: rejected. It would have cost
  a kind's wiring in core and both apps and a second copy of the book reader,
  and an old phone, which tells a module's kind by its tables, would still have
  installed one as a dictionary. Article bodies come to the lexicon as 3.1.
- **Skipping headword dictionaries in every exact-key read**: rejected. That
  read is also how the Mac opens a search hit and follows an entry link, and
  how the agent looks words up, so none of them would have opened an article.
- **Offsets in Characters**: approved first on core's word that the compiler
  counted Characters, which was wrong. Core's styles and the phone count code
  points, and all 379,431 of BDB's annotations equal their code-point slice.

## Consequences

The outline lives in `senses_json`, so the compiled schema is unchanged and a
phone that does not read the tree shows top-level text only. A nested lexicon
enters the embedded bundle only once both apps read the tree.

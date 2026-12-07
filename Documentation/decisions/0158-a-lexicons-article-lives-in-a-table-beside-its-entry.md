# 0158. A lexicon's article lives in a table beside its entry

A Bible dictionary's entry is an article: a headword's body as blocks, as a
book's section is, rather than senses. In lexicon 3.1 (decided by the owner on
2026-12-03 and 2026-12-06; `../LexiconArticlesPlan.md`) the entry stays a row of
`dictionary_entries`, its headword in `lemma` and its senses, if any, in
`senses_json`. Its article is a row of its own in `dictionary_articles`, with
its blocks as written, its words for search and its own search index. Article
words are kept out of the entry's `search_text`. The Mac text-searches the
active dictionaries on every Strong's lookup, and the phone keeps its own search
over `lemma` and `search_text`. Article words there would be scanned on every
tap, and a reader from before articles would find entries by words it cannot
show. It shows the headword with no body instead. A link in an article names
another entry by its key (`{kind: "dictionary", entry, anchor?}`), matched as a
lookup matches keys, without ASCII case.

## Considered options

- **The article in the entry's row** (`senses_json` or `metadata_json`, its
  words in `search_text`): it costs every Strong's lookup on both apps, and an
  older reader finds an entry by words it cannot show.
- **A new module kind for article dictionaries**: the owner chose one kind, a
  lexicon carrying senses in 3.0 and articles beside them in 3.1, so a word
  entry can hold both.
- **Each dictionary as a book module** (a section per entry, its id the key):
  it needs almost nothing new from core, but it loses the Dictionary tab, search
  by headword, and an article beside a Strong's entry's senses.

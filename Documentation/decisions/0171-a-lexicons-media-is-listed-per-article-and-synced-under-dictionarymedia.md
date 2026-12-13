# 0171. A lexicon's media is listed per article and synced under DictionaryMedia

Store only the media an article names in `dictionary_articles.media_json`.
Opening an article then reads a bounded list, and the phone can copy the
column with the article without changing its modules table. Each file syncs
under `DictionaryMedia/<module>/<file>` so a commentary with the same ID
cannot claim it, even after the lexicon is removed.

## Considered options

- A single `module_metadata.media_json` would avoid repeating an entry
  shared by two articles. It would make opening either depend on the
  whole lexicon's list and require separate storage on the phone.
- Reusing `CommentaryMedia` would let a module inherit a different kind's
  pictures. The Mac and phone also keep separate folders for this reason.

## Consequences

- The Mac publishes first copies placed by hand in `Media/Dictionaries/<id>`.
  The phone uses `DictionaryMediaCache/<id>` beside its module cache.
  A shared lexicon carries references only.
- A book called `Dictionaries` loses its legacy `Media/Dictionaries` folder,
  just as a book called `Commentaries` lost its own. Otherwise it could
  read and publish every lexicon's pictures.
- A phone that copied the articles before it had the column keeps them
  without pictures until the module's file hash changes.

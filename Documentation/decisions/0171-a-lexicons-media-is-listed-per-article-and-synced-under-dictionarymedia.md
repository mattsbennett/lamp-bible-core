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
  A `.lamp` can carry a lexicon's pictures in `module_media`, and an import
  places them there (from 2026-12-22): pictured editions too large for the
  bundle are published as downloads of their own. An app from before this
  drops the table and keeps the text.
- An import finds a lexicon's named pictures with the bounded read an install
  uses (32 MiB of lists, 20,000 names). A lexicon past that which carries
  its pictures is refused whole, and its plain file still goes in. The
  largest here names fewer than 300.
- On the phone, a failure between putting in a lexicon's database and its
  portable file takes back the pictures just placed, as for a book or
  commentary. Importing the file again places them.
- A book called `Dictionaries` loses its legacy `Media/Dictionaries` folder,
  just as a book called `Commentaries` lost its own. Otherwise it could
  read and publish every lexicon's pictures.
- A phone that copied the articles before it had the column keeps them
  without pictures until the module's file hash changes.

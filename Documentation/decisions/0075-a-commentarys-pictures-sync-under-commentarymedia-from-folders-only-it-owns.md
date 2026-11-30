# 0075. A commentary's pictures sync under CommentaryMedia, from folders only it owns

Status: Accepted, 2026-11-30. Step 7 of `../RichModulesPlan.md` (0029): core
7fe6ab2 (a picture already on the server named as the one sent) and 86773df
(the kind), landed the same day as the Mac's 7.2 (Mac f1e2a367..e5fb285d, record 0095) and the
phone's 7.3 (iOS 930d787..7536042). Held by `LampBookMediaFilesTests`,
`LampBookMediaFilesPublicTests`, `LampSyncBundlePassTests`,
`LampSyncReferencedMediaTests`, `LampSyncFolderLibraryTests` and the
`filePlanAction` and `deleteTarget` tables in `SyncModelConformanceTests`.
Planned by Fable, built by Opus agents, reviewed by Codex over six rounds on
7.1 and by each app's session on its own half.

## Context

Step 6 (0074) found a commentary's pictures on a device:
`Media/Commentaries/<module>` on the Mac, and whatever folders the phone
handed in. Nothing carried them
between devices. A 2.3 commentary names its pictures in each volume's
`media_json`, and the files live outside the `.lamp`, so a device without
them shows the notes with their pictures missing. Book media had a sync path
(`BookMedia/<module>/<path>`), but it refuses an id another kind holds, and
its folder rules were written for books, whose names may be nested and
escaped.

Every synced kind needs explicit membership, or a deletion resurrects and a
stray copy not named for its id shadows the real one. The converter
therefore uploaded nothing until the kind was agreed with both apps.

## Decision

- **A new media kind, `CommentaryMedia/<module>/<filename>`**, exactly three
  parts, beside `BookMedia`. It is never listed, uploaded only where absent,
  and never deleted as a file: a commentary's pictures stay on the server
  after it is removed, as a book's do. A series' volumes share their
  module's folder; the series compiler already refuses one name or id given
  two ways. A format-3 library held nothing there, and a build without the
  kind skips the path and keeps its manifest entry.
- **Local homes: `Media/Commentaries/<module>` on the Mac,
  `CommentaryMediaCache/<module>` on the phone.** The phone's folder is
  beside its `ModuleMediaCache`, not in it. In the cache every kind shares, a
  removed book's leftover pictures would be published as a same-id
  commentary's. A folder inside the cache would be a book's folder too,
  since every name there is some module's (both found by Codex). Core
  builds both apps' folders (`libraryFolders`, `cacheFolders`), so the apps
  name one folder each and decide no rule. A commentary's pictures are
  gathered, installed and named only through folders only commentaries use
  (`kindOnly`).
- **A module id in a `CommentaryMedia` path is one plain ASCII name**, as a
  filename is (`isPlainMediaPath`): ASCII letters, digits, `.`, `_` and
  `-`, not starting with `.`, 255 bytes at most.
  `kind(of:)` refuses any other, so `==`, a `Set`, SQLite and a volume that
  normalizes names all take it as one spelling, and no `/` followed by a
  combining mark can hide in it. A commentary whose id is not plain syncs no
  pictures, and says so (`LampBookMediaFiles.unsynced(commentaryID:)`).
- **A folder is a commentary's only under its own spelling on disk**
  (`isNamedAsItself`). Its parent's listing must hold no name the volume
  takes for it unless one is its name byte for byte. On a volume that
  ignores case, `Media/Commentaries/study` opens a removed `Study`'s folder,
  whose pictures are not this commentary's; such a folder reads nothing and
  takes nothing in. A parent that can't be listed says nothing about whose
  its folder is, so it is no commentary's (found by Codex). The answers are
  kept for a pass, one listing of a parent rather than one per picture,
  which had cost the Mac 2.7 s over a thousand pictures. Only a positive is
  kept: a folder missing or under another spelling is asked about again, so
  `Study` restored in Finder or Files mid-pass stops `study` taking
  anything in (found by Codex).
- **Each pass builds every commentary's folders against every commentary id
  it meets** (`CommentaryIDs`): those installed here and those the server
  holds pictures for, each spelling kept as bytes. `Study` and `study`,
  both named by the server and neither installed, would share one folder on
  a volume that ignores case and each publish the other's pictures; neither
  gets the folder (found by Codex).
- **Recovered membership adds no member the bundle could not already
  hold** (7fe6ab2). A pass that sent a picture and then failed to write its
  bundle left it on the server and named nowhere. Media is never listed, so
  nothing adopted it. Now a refused upload whose bytes match is this
  pass's write (`settleByBytes`), named where the bundle names no spelling
  of it, under three limits. It never restamps a member already named: a
  server whose media reads name no revision would otherwise move its stamp
  on every pass. It never adds a case alias of a member, or of a file this
  pass wrote. It never comes back over another spelling's tombstone, since
  those are the deleted bytes. Each limit is checked again against the
  bundle each update attempt merges into, since two passes at once could
  each recover one spelling. All four were found by Codex.
- **Nothing is fetched by a name the server holds only under another
  spelling.** From a server that ignores case, `plate.jpg` asked for is
  `Plate.jpg`'s bytes, an older picture (found by Codex).
- **A folder at a picture's path is reported and left.**
  `LampSyncReferencedMedia.downloadMissing` passes over a file already at a
  path, since a path's bytes never change. A folder there is not the file
  and may hold anything, so it is reported
  (`LampSyncReferencedMedia.DownloadError.placeIsAFolder`) and the phase does
  not complete (found by Codex). A real read failure in the same phase wins
  over it: a caller may read a folder in the way as "not there yet", and a
  failure beside it must not pass for that (found by the phone's session).
- **Arrival.** A picture arrives as a manifest member, as a book's does. The
  phone also fetches by name what a commentary's media names when it is
  installed: `LampBookMediaFiles.referencedMedia(ofCommentary:media:…)` and
  its `mediaJSON` form. The Mac reads the volumes' media through
  `LampLibrary.commentaryMedia` (5216ea7), which has no row limit and no
  file hash to read. The Mac dropped its by-name fetch, so its pictures
  arrive as members only.
- **The first copies are published from the Mac.** The converter that
  builds a personal commentary writes neither the Mac's library nor the
  sync server. Its staged pictures folder is copied by hand, by the owner,
  into the Mac's `Media/Commentaries/<module>/`, and the Mac's next pass
  publishes it. A personal module is listed as restricted in the modules
  repository's `CONTENT_RIGHTS.json`, so no release bundle carries it or
  its pictures.

Rejected:

- **The shared `ModuleMediaCache/<module>/` on the phone**, as Revision 1
  planned. A book removed and a commentary of its id installed after it
  would publish the book's pictures as the commentary's.
- **`ModuleMediaCache/Commentaries/<module>/`**, the first fix. Every name in
  the cache is some module's, so that folder was also a book called
  `Commentaries`'s, and an older phone's files for it would read as a
  commentary's.
- **Reusing `BookMedia`** for commentaries. It refuses an id another kind
  holds, and its paths may nest and escape, which a commentary's never do.
- **Folders compared as `String`s or a `Set` of ids**, which take `é` and
  `e\u{301}` for one id.

## Consequences

- One synced kind more in both apps' exhaustive switches. The kind, the
  Mac's 7.2 and the phone's 7.3 were pushed the same day.
- A by-name fetch that fails with anything but file-not-found fails the
  install. On the Mac the module is already held, so the next pass records
  it without importing again, and the picture arrives later as a member; on
  the phone the next pass tries again. Both end with the picture once it is
  published, and neither loops.
- Recorded edges:
  - **A commentary that appears mid-pass on a case-sensitive server.**
    Between the Mac gather's listing of `Commentaries/` and
    `LampSyncBundlePass`'s own listing, a commentary `R` can appear beside an
    installed `r`. The pass can then install `r` and upload `R`'s first copy
    from the Mac folder they share. Follow-up: a check at send time in the
    pass, which touches the sync boundary.
  - **The Mac's `EXDEV` date restore.** When the library's sync staging folder is on another volume from `Media/Commentaries`, the Mac stages a picture beside its folder instead; if that install then fails, it restores the folder's modification date, so a picture added to that folder during the failed install can go unnoticed until some other change starts a pass: late, never lost. Recorded with the Mac's 7.2.
  - **A hand-renamed file.** On a case-insensitive volume, a file whose case
    on disk differs from `media_json`'s name uploads under one spelling and
    is fetched under the other.
  - **Removing a module leaves its media folder**, for every kind
    (`LampLibrary.remove` deletes the module and its database only). On a
    case-insensitive volume a later module whose id differs only by case
    would find those files, and create-only uploads could make them the
    server's copies. Follow-up: removal deletes the module's media folder
    for every kind (0074).
  - **A failed picture is fetched by the next pass**, for both kinds, with
    no retry of its own. Follow-up: an automatic retry for books and
    commentaries alike.
  - **Book media's orphaned-cache exposure** on the phone, from before step
    7. `outgoing(books:)` gathers a manifest-named book from the shared
    `ModuleMediaCache/<id>`, and the published book ids include remote-only
    ones, so a deleted module's leftover files could be published as a
    book's. Follow-up: gather a remote-only book id only from a folder only
    books use, as commentaries now do.
  - The Mac's first-poll baseline gap (Mac b218520e), from before 7.2,
    affects every kind that is never listed. Follow-up: core and Mac.

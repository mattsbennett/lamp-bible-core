# 0095. The Mac syncs a commentary's pictures from Media/Commentaries

Status: Accepted, 2026-11-30. Mac f1e2a367..e5fb285d, on core 86773df (7.1). Step 7.2 of `../RichModulesPlan.md` (0029), the
Mac's half of syncing a commentary's pictures. Core's half is 7.1 (landed as
86773df, with its settle fix) and the phone's is 7.3. All
three land the same day. Held by `LampSyncLocalWorkTests`,
`LampSyncLocalFilesTests`, `LampSyncMacPassLibraryTests` and
`LibrarySyncControllerPassTests` in the Mac's tests. Reviewed by Codex over
seven rounds, after which the loop closed, and the plan revised by Fable after the
second.

## Context

Core 7.1 adds `LampSyncFileKind.commentaryMedia`, kept at
`CommentaryMedia/<module>/<file>`. It is media: never listed, uploaded only
where absent, never merged, and never deleted as a file. A commentary's
module holds only its pictures' metadata (each volume's `media_json`), so a
library's copy of the files is the only copy. The Mac keeps them in
`Media/Commentaries/<module>/`, a folder only commentaries write to, and it
publishes the first copies.

## Decision

- **One writer.** A commentary's pictures reach this Mac only as manifest
  members, as a book's do. The pass's own download is the one thing that
  writes them. Installing a commentary fetches nothing by the names its
  volumes give. A first sync therefore fetches each picture exactly once. A
  picture whose fetch fails is that picture's failure alone: the commentary
  is installed and recorded, and the next pass brings the picture without
  fetching the commentary again.

  The next pass is whichever runs next, for any reason: the same as for a
  book's picture whose download fails, or whose body is not on the server
  yet. Nothing starts a pass for it alone. A picture is never listed, so no
  folder probe sees it missing, and the bundle that named it has already
  been taken in. An automatic retry was built and taken back (b62f8322,
  reverted by 012369b2, after the branch was rebased onto 4b326418). Review found three faults in it:
  - a pass that stopped never spent a try;
  - its filter on failure lines missed a body that was not there yet and
    caught upload conflicts;
  - it did not count tries per picture.

  And a book's pictures have the same gap with no retry at all. A retry
  belongs to both kinds together, built on the pass's own download results,
  as a follow-up.

  An earlier version fetched each picture by name as its commentary
  installed. That fetched each picture twice on a first sync, and gave the
  Mac a second writer that had to repeat every rule the pass already keeps.
  It also needed the pass's read to tell an absent file from a failed read.
  It is gone, and `LibrarySyncError.incompleteRemoteImport` is back as that
  read's error.
- **Gather.** `LampSyncLocalFiles.commentaryMedia` hands core's
  `outgoing(commentaries:remotePaths:folders:)` the commentaries with a file
  to publish and the manifest's paths, with the placement's folders. A
  picture put in a commentary's folder by hand is published on the next pass.
- **Placement, once a pass.** The gather builds a `CommentaryMediaPlacement`
  from three things it already has:
  - the one `installedModules()` call it already makes;
  - the manifest;
  - one listing of `Media/Commentaries`.

  The pass library gets it through a box (`LampSyncMacPassLibrary.Placement`)
  and places every picture through core's
  `installURL(forCommentaryRemotePath:folders:)` with its cached folders. It
  asks the library nothing: a study Bible's 314 pictures install without the
  modules being listed even once.
- **Plain IDs, and who owns a folder: one rule.** An ID has a folder only if
  both hold:
  - it is one plain ASCII name, by the rule a commentary's media names keep
    (letters, digits, `.`, `_` and `-`, not starting with `.`);
  - no other commentary ID this pass knows of differs from it in bytes while
    naming the same folder on this volume (`volumeKey`).

  The IDs it knows of are, every one:
  - the commentaries installed here;
  - those the manifest names as modules (`Commentaries/<id>.lamp`), which the
    pass may install;
  - those whose pictures the manifest names;
  - the raw names of the folders on disk;
  - every commentary the pass itself installs (`add(commentary:)`), however
    it found it. This includes a module the server's listing shows that no
    manifest names yet, which the gather cannot see, because the listing
    comes after it. Downloads go in path order, and `Commentaries/` comes
    before `CommentaryMedia/`, so every module is installed before any
    picture is placed. The placement therefore answers from every commentary
    the pass brings, by whatever way it found one. Found by Codex, in this
    case: `R` installed, and `r.lamp` found by the listing in the pass that
    takes `R`'s picture.

  So `study`, arriving in the same pass as `Study`'s pictures, keeps both out
  of the folder they would share. A removed commentary's leftover `study`
  folder is never `Study`'s, and two IDs the server names alone, `X` and `x`,
  both get no folder.

  `LampModuleIdentifier` allows more than plain names: `John Study` installs
  and syncs its module. Its pictures here are neither published nor refused.
  Rather than pass over them in silence, the gather reports one gap for the
  whole commentary, with why, in the pass's "not sent" line. Core 7.1 also enforces plain-ASCII
  module IDs in `kind(of:)` and keeps its own ID index over installed and
  manifest-named IDs, so the phone matches. The Mac keeps its own rule too,
  because the folders on disk are only the Mac's to see.

  The ASCII rule comes from a probe: a non-ASCII name has no stable spelling
  on disk. `FileManager` made `Café` composed (U+00E9) and listed it back
  decomposed (`0043 0061 0066 0065 0301`). The library's APFS volume is
  insensitive to both case and normalization, so `Cafe\u{301}` and `café`
  both found that folder. Without the rule, an ID would differ in bytes from
  its own folder, and a composed and a decomposed ID would share one.
- **One fold: the volume's.** `CommentaryMediaPlacement.volumeKey` folds
  case and ignores normalization, as core's `fileSystemKey` does. It is the
  one function behind both questions the placement asks: which folder an ID
  names, and which picture a name is. A second probe made pairs on the
  library's APFS volume and asked for the other name. `volumeKey` agreed with
  the volume on all thirteen. `lowercased()`, the fold this replaced, missed
  four: `ſtudy`/`study`, `straße`/`strasse`, `ﬁ`/`fi` and `ς`/`σ`. Both
  folds kept `İ`/`ı` apart from `i`, and `Ａ` apart from `a`, as the volume
  does.
- **Refusals (`decisions/0013`), one manifest member at a time.**
  `CommentaryMediaPlacement.refusal(forRemotePath:)` leaves a picture alone
  where:
  - its commentary has no folder here;
  - a link, or anything but a folder, is on the way from `Media` down;
  - something other than a file is in its place;
  - its folder holds something of another spelling of its name that the
    volume takes for it (`volumeKey`). The pass then excludes both spellings,
    so the copy here is not published either.

  Each folder's names are folded once a pass into an index from name to
  spellings, so each member looks at its own group alone. N members over M
  files cost about N + M folds, not N × M.

  The gather asks these questions of what the placement read once. Core's
  rule that a folder is used only under its own spelling is asked through
  `LampBookMediaFiles.names(_:itselfAmong:)` once an ID, against the names
  in the placement's single listing of `Media/Commentaries` that fold as the
  ID does. Whether the way down is clear is asked once per folder. Before this, each member listed and folded
  `Media/Commentaries` again (2.7 s for 1,000 members over 300 folders). An
  install still asks core live, through `installURL`.

  `Media/Commentaries` there and unreadable is not empty, since whose a
  folder in it is cannot be told: each picture the manifest names is
  refused with that reason before anything is fetched.

  An install asks core's rule afresh once `Media/Commentaries` has moved
  since the placement listed it (`isStillNamedAsItself`): one look at the
  folder's date per picture, and a new listing only when it changed. A
  folder `R` swapped mid-pass for a leftover `r` is then not written into,
  whatever core's `installURL` remembered of `R` earlier in the pass.

  Each refusal goes into `Gathered.refused`, so the path is neither fetched,
  published nor recorded, and is reported. The refusals walk the manifest's
  members, not what is on disk, so a folder of the person's that no
  picture's path names is never reported. Found by Codex.
- **A first copy goes up only in a pass that installs no new commentary,
  and whose listing was read.** Core's pass has no hook at send time: its
  upload loop copies each planned file and PUTs it, with no callback per
  path. A planned upload therefore cannot be asked again after the pass
  installs a commentary that shares the picture's folder.

  So the invariant is fixed at the gather:
  - a commentary picture can go up `.ifAbsent` if the manifest does not name
    it, whatever this Mac recorded of it. That includes one sent by a pass
    whose bundle write then failed. A picture the manifest does name can
    also go up if this Mac has no revision of it;
  - every such picture is withheld (`Gathered.withheld`) in a pass where the
    listing of `Commentaries/` shows a commentary new to this Mac. That
    listing is what the pass installs from. A manifest naming a module whose
    file is gone from the server installs nothing, so it holds nothing back;
  - it is withheld too when that listing cannot be read. A listing error is
    an error, never an empty folder.

  The next pass builds its placement from what is then installed. The cost
  is that a first copy waits one pass after a commentary new to this Mac
  arrives. A commentary already installed and changed is no new name and
  changes no folder's owner, so its update holds nothing back. A pass with
  nothing to send for the first time lists nothing. Found by Codex four
  times:
  - `r.lamp` only in the listing;
  - a listing error;
  - a stale manifest module that held every picture back for good;
  - a picture sent and not named.
- **No revision probe for a commentary's pictures.** The gather leaves
  `CommentaryMedia` out of `revisionsOfUnlistedMembers`. The plan decides a
  picture by whether this Mac holds it, never by its revision
  (`LampSyncFilePlan.change` for media), and `asksForRevision` asks nothing
  of media. On a folder provider, the probe read and hashed every picture the
  manifest names, and on iCloud downloaded each evicted one, on every pass.
  Found by Codex. A book's pictures still go through the probe, as a
  follow-up.
- **Install never replaces.** A picture is copied beside its place under a
  hidden name, then moved in with `renamex_np(RENAME_EXCL)`.

  The staging folder is sync's own, `.lamp-sync-staging` at the library's
  root, not the picture's folder. Making and removing a file in a
  commentary's folder moves that folder's date, which `LampSyncLocalWork`
  reads as work here, so a picture that kept failing to go in would start a
  pass for ever. Only where that folder is on another volume (`EXDEV`) is the
  picture staged beside its place, and then the folder's date is put back if
  it does not go in.

  Some volumes, such as SMB, have no exclusive rename. There it falls back
  to `link(2)`, which also fails where anything is there. Without links it
  looks at the place and, still empty, renames the staged copy in.

  The final path never holds part of a picture. The one window left is the
  instant between that look and the rename, on such a volume alone: a file
  put there then would be replaced. An earlier fallback wrote into a file
  made new with `O_EXCL`. A crash could leave that file truncated, and the
  next pass would trust it as held, so it is gone.

  The calls are a seam (`ExclusiveMoves`) a test can fail. Nothing at the
  destination is ever removed:
  - the same bytes already there count as the install done;
  - different bytes, including a picture of another spelling the volume takes
    for this one, or one that arrived mid-install, throw
    `PassError.anotherPictureIsHere`;
  - anything but a file throws `PassError.occupied`.

  In each failure case the pass records nothing.
- **Folder marks.** `LampSyncLocalWork` stats `Media/Commentaries` and each
  folder in it (N+1 stats, no listing of pictures), so a picture put there by
  hand starts a pass. A folder's date is the right signal because a picture
  is written where absent and never rewritten.

### The two switches that fall to a default

- **Republish after a download (`LampSyncMacPassLibrary.reconcile`).**
  `.commentaryMedia` stays in `default: continue`, so nothing is republished.
  Media is never merged, so the plan never routes it to `reconcile`. Even if
  it did, what arrived is what this Mac holds at that path. Republishing
  would only offer an `.ifAbsent` write the server refuses.
- **Workspace candidates (`LampSyncLocalFiles.workspaceFiles`).**
  `.commentaryMedia` stays in `default: return nil`. The workspace exporter
  places only `Workspaces/…` paths, so it never produces a `CommentaryMedia/…`
  path. If it did, it would not be a workspace's file to publish: the
  commentary gatherer owns that kind, and a second producer would offer one
  path from two places.

## Depends on

**Core's settle fix (7.1).** With one writer, a picture reaches other
devices only once the manifest names it. A pass can upload a picture and then
stop before its bundle update: a crash, a quit, a network drop, a refused
bundle write, or a write that was sent but not confirmed. A probe through the
fake server showed what happened next before core's fix, at a5f234c:

1. The publisher's next pass sent the picture `.ifAbsent` and was refused.
2. `settleExistingMedia` read the picture back and recorded it locally, but
   never added the path to `written`. Media is never listed, so the path was
   not adopted either.
3. The manifest never named the picture, and another Mac never received it.
4. The publisher sent it and read it back in full on every later pass.

Core's settle fix ("Name in the bundle a picture already on the server as the
one sent", 50383ec, amended as 7fe6ab2 to respect tombstones of another
spelling) makes the same bytes found at the path this pass's write, for book and
commentary media alike. It names the picture in the bundle, rechecked against
the bundle each update attempt merges into. A picture already named keeps its
stamp, and one named under another spelling is not named twice. 7.2 is
correct only with it. `aPictureSentWithoutItsBundleIsNamedByTheNextPass`
holds the recovery across two Macs. It passes on 1ef982d and on the final
49b302b, and failed on a5f234c.

**What core 7.1 now does that the Mac relied on doing itself:**

- **`CommentaryIDs`:** one index of IDs per pass. The placement keeps its
  IDs in it, and calls core's `installURL(forCommentaryRemotePath:ids:folders:)`
  and `outgoing(commentaries:remotePaths:folders:)` with them.
  - Ownership is now core's rule: `libraryFolders(…otherModulesOfKind:)`
    over those IDs is exactly the Mac's old byte-different, same-folder
    check, so the Mac's copy of that rule is gone.
  - The Mac still adds what core's index does not hold by itself: the
    manifest's modules, the folders on disk, and the commentaries the pass
    installs.
- **A folder is used only under its own spelling (`isNamedAsItself`):** this
  is the Mac's on-disk rule, now applied to reads, installs, gathering and
  `url(for:in:)` alike. The Mac still counts the folders on disk among the
  IDs, so the gather can say why a picture is refused and report a
  commentary whose pictures cannot sync.
- **The commentary folder root is checked for links:** the Mac still checks
  the whole way down from `Media` for anything that is not a folder, which
  core does not.
- **Plain-ASCII IDs in `kind(of:)`, with `UnsyncedCommentaryID`:** a
  `CommentaryMedia` path for a non-plain ID is never a member, and core
  reports each file of such a commentary with that reason. On the Mac that
  report cannot fire, because the placement gives a non-plain ID no folder
  to gather from. The one report is the Mac's: one gap per commentary,
  whose reason is core's own (`LampBookMediaFiles.unsynced(commentaryID:)`).
  The same call decides which IDs are plain, so the Mac keeps no copy of
  the rule.

## Edge cases left as they are

- **A commentary appearing on the server between the gather's listing and
  the pass's own.**
  - *Trigger:* two commentaries whose IDs differ only in case, on a
    case-sensitive server, the second appearing in the seconds between the
    two listings.
  - *Impact:* the pass installs it and still sends the first copy it
    planned for the other, from the folder they then share on this Mac. One
    picture is published under the wrong commentary's path.
  - *Why it stays:* closing it needs core's pass to recheck a planned upload
    at send time, which it has no hook for. Asked of core as a follow-up.
- **The cross-volume staging's date restore.**
  - *Trigger:* only where sync's staging folder is on another volume than
    the picture's. A picture is staged beside its place, fails to go in, and
    the person adds another picture to that folder during the attempt.
  - *Impact:* putting the folder's date back hides the addition from
    `LampSyncLocalWork` until something else starts a pass. The picture is
    not lost, only late.
  - *Why it stays:* the usual staging, at the library's root, never touches
    the folder.

## Follow-ups

- **A retry for a picture whose download fails**, for a book's and a
  commentary's alike (see "One writer").
- **A send-time recheck in core's pass**, so a planned upload can be asked
  again after the pass installs a module. That would close the first edge
  case, and let a first copy go up in the pass that brings a commentary.
- **The first poll after a pass takes the bundle's revision as its baseline
  without syncing** (`syncRemoteChangesIfAny`, since b218520e, 2026-10-28).
  Suppose another device writes the bundle after this Mac's pass ends but
  before its first poll. Its change is not seen until something else starts
  a pass. This is not new with 7.2, and not particular to media: it applies
  to every kind. The folder probe catches a listed file changed meanwhile.
  It cannot catch anything carried only by the bundle or never listed, and
  that includes book and commentary pictures. A fix is to compare against the
  bundle revision the last pass processed. That is for core and the Mac
  together.

## Consequences

- A commentary removed here leaves its pictures on the server for good.
  Media is never deleted as a file, and that does no harm. Its local folder
  stays too, and is not published again unless the commentary comes back or
  the server names it.
- A picture whose commentary was removed before any pass named it stays
  unnamed. That covers one never published, and one uploaded by a pass that
  stopped before its bundle update. The settle fix only reaches a path the
  gather still produces, and the gather produces a commentary's pictures only
  while it is installed or named by the server.
- A picture left alone is reported on every pass until the person moves
  what is in its way. That is 0013's one line per pass.
- The pass itself still matches refused spellings with `lowercased()`. On
  this Mac that only matters for a name `volumeKey` and `lowercased()`
  disagree on, and no such name is plain.
- A pass with a first copy to send makes one more request, a listing of
  `Commentaries/`, which core's own listing repeats moments later. It goes
  once core's pass can recheck a planned upload at send time. A first copy
  waits one pass after a commentary new to this Mac arrives.
- A download that meets another spelling of its path is guarded here for a
  commentary's pictures only. For every other kind it is a recorded core
  follow-up.
- Core's `Verification/coverage.json` boundary for `LampSyncLocalWork.swift`
  lists what the marks cover ("modules installed and removed, decks,
  workspaces and skills"). It should add a commentary's pictures. No Lean rule
  changes: the plan's decisions for a media kind are unchanged.

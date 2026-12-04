# 0136. A still's name stands for its bytes

Status: Accepted, 2026-12-02. `lamp-bible-macos`: `LampDesignTool.stillName`
and `writeStill`, which both `render_design` and Studio (`LampStudioStill`)
write through, and `LampAnimationRenderer.publish`'s staging; held by
`StudioStillTests`. The slide design layer plan's item 10
(`../SlideDesignLayerPlan.md`), its fourth commit, ruled by Fable after four
Codex rounds. Amends 0115 (`render_design` named a still by eight hex
digits) and, from 2026-12-04, 0026: `render_animation` and `prepare_video`
name what they write by sixteen digits too, through
`LampAnimationRenderer.fingerprint`.

## Context

Item 10's fourth commit put Studio's stills into the library's shared
`Presentations/Assets`, named as `render_design` names its own: the page's
name and the first eight hex digits of the JPEG's SHA-256. At 32 bits two
different pictures of one template can share a name, and the publisher
replaces what is there, so a deck already naming that file would silently
show another picture, while sync, which takes a deck's picture to be the
same file at its path for good (0007), kept the old one elsewhere. Four
rounds of compare-and-reuse followed (**Rejected**), each finding new faults
in the machinery the last one added.

## Decision

**A still's name is a pure function of the page's name and the still's
bytes, long enough to stand for them: `<stem>-<16 hex>.jpg`. It is always
published, replacing what is there, which under that name is the same
picture.**

- **Sixteen hex digits, 64 bits, for `render_design` and Studio alike**,
  through one function, `stillName`. A replace, a race between two writers
  and an import under the same name all write the same file. A name of
  eight digits already in a deck stays valid: it is only a name.
- **The stem lowercased**, so a name is the same on a case-sensitive and a
  case-insensitive volume, and the asset prune, which compares names
  exactly, never takes `Cards-…` and `cards-…` for two files.
- **Cut at a character**, so the whole name stays under 255 bytes, and
  staged under a short name of its own (`.lamp-<uuid>-<n>`), so a name that
  fits the folder is never too long to stage.
- **One path, one cancellation check:** the publisher stages the still,
  checks for cancellation, then renames it in. A write cancelled before then
  places nothing.
- **Off the main actor for Studio.** Studio's drawing stays on the main
  actor, as WebKit does, and its still is encoded, hashed and written off
  it, the cancellation passed on (Codex, on this ruling's commit).
- **`render_animation` and `prepare_video` name by sixteen digits too**,
  `<stem>-<16 hex>.mp4` and `.jpg`, the stem cut at a character so the name
  stays under 255 bytes but not lowercased: each has one writer, which
  names a page's or a video's outputs from that file's own name. Their
  eight-digit files already in decks are read as any name is, and
  `prepare_video` still lists an eight-digit file named as the video's
  among its earlier copies.

## What a replace costs sync

Nothing goes up again. A deck's pictures are media to sync
(`LampSyncFolderLayout.isMedia`): uploaded only where this client never
uploaded them, never compared or merged after (`LampSyncFilePlan`), so a
still replaced by the same bytes is not sent. The rename does change the
`Assets` folder's modification date, which the Mac's change marks read
(`LampSyncLocalWork`), so it starts a pass that finds nothing to send; and
the file's new inode misses the digest cache (0007), so that pass hashes it
once more.

## Limits

- **A file brought in under a name its bytes don't match**, by hand or by a
  tool that names otherwise, can be replaced by a true still of that name,
  or replace one: the flat folder's old exposure, which names that stand
  for their bytes don't close.
- **A gap in a replace.** The publisher sets the file it replaces aside
  before renaming the new one in, so it can put a set back whole; for that
  moment the name is empty, and a backup listing the folder then would leave
  the still out. It needs the two in the same instant.
- **A cancellation just before Studio's writer is watched.** Studio's
  writer starts as a task of its own a moment before the cancellation
  handler is in place; a cancellation in that moment isn't passed on, and
  the still is placed, as a drawing that landed would place it.
- **`Assets` moved while a still is encoded.** Studio holds the library's
  `Assets` open from the start of the writing; a folder moved or replaced
  meanwhile gets the still, and the deck names one the new folder lacks
  until it is drawn again.
- **A deck's folder swapped while a design is drawn.** Replaced by another
  ordinary folder between `render_design` reading the deck and opening the
  `Assets` beside it, the new folder's page is drawn in the old deck's theme
  and gets the still; only the workspace's own agent can do it, nothing
  leaves the workspace, and a deck at the top has the same race.
- **A stem spelled two ways and cut.** A page named with `é` composed and
  one with it decomposed are one file on APFS, but cut to the byte limit
  their stems can differ, so the same still can be written under two
  names. Only for stems over two hundred bytes.

## Rejected

Four rounds of compare-and-reuse, so they aren't proposed again:

- **Reusing a file of the same bytes, and naming a still by sixteen digits,
  then all of them, where the name held other bytes** (round 1). It needed
  a comparison read, which round 2 bounded, and left a race between the
  check and the placing.
- **Placing with a rename that refuses a taken name** (round 2). Not every
  volume has one; the publisher written for it lost the cancellation check
  and staged under a name too long to fit (round 3).
- **Reverting to the shared publisher behind the comparison** (round 3).
  On a case-insensitive volume it reused `Cards-…` and returned `cards-…`,
  which the prune would delete; its reuse skipped the cancellation check;
  and the publisher's own staging name was still too long (round 4).
- **Resolving a name clash at import**, renaming the incoming still and
  rewriting its deck: a second writer of names, for a clash 64 bits make
  vanishingly rare.

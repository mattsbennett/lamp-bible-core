# 0081. A scratch copy sits in a folder made for it

Status: Accepted, 2026-11-29. `LampSyncScratchFile.with` and `folder()`, the
upload clone and the merge's fetches in `LampSyncBundlePass`, and the
conflict-version copies in `LampSyncDirectoryStore`. Held by
`LampSyncScratchFileTests`, `aVersionsCopyIsNotSweptAndLeavesNothingBehind`,
and the three launch-sweep tests in `LampSyncBundlePassTests`.

## Context

Core stages sync bodies in temporary files named `lamp-sync-<UUID>`. A pass the
system kills leaves them behind, so the iOS app sweeps them at launch
(`TemporaryFileSweeper`). The sweep runs off the main thread beside the first
pass, so that pass is not held up. It lists the temporary directory once,
looks only at the entries directly in it, and removes each one named `lamp-`
and a UUID (or `NSIRD_`, a bare UUID, or a UUID database) whose modification
date is older than the launch. Being older than the launch is what tells it a
file is not this run's.

That is true of a file this run writes. It is not true of a copy. Many scratch
files are filled by one: `FileManager.copyItem` in a folder store's
`read(path:into:)`, the APFS clone an upload is sent from, the copies of an
iCloud conflict version. A copy keeps its source's modification date, so a
scratch copy of a module last changed yesterday is, the moment it exists, an
entry the sweep removes. Between the sweep's listing and its reaching that
entry, a pass can make the copy and be reading it: a download being
installed, an upload being sent, a version waiting to be merged. The window
is the sweep's one pass over the directory at launch, which is also when the
first sync starts. A swept upload fails that file, and the next pass sends
it. A swept download or version fails partway through its install or merge.

The scratch sites: `LampSyncScratchFile.with` for every read to a scratch
(folder store reads, the pass's downloads and media checks, the archive
read, conditional-write confirmations, the format-four move, `readPrefix`,
the settings store's reads, and the Mac's kept-library check), and three that
cannot use `with`: the upload clone, whose lifetime is one loop iteration;
the merge's fetches, which must all be held until the library merges them
together; and conflict-version copies, which outlive the read and belong to
its caller.

## Decision

The sweep judges an entry directly in the temporary directory, so a copy is
never such an entry.

- `with` makes a folder `lamp-sync-<UUID>/`, dated now, hands its body a
  path inside it, and removes the folder afterwards, also when the body
  throws. The folder is what the sweep sees.
- `folder()` makes such a folder for the two sites that hold their files
  longer than one call. The upload clone is made in one, removed by the
  existing `defer`. A folder that cannot be made is its own failure for that
  path, not "changed during the pass". The merge's fetches are made in one
  folder for the whole call, which replaces the list of scratch files.
- A conflict version is copied into a fresh folder, dated now there, and
  moved out to a bare scratch name, and the folder removed. The caller still
  gets one file directly in the temporary directory to remove, and there is
  never an old-dated file at a scratch name. The only reader, the settings
  store's `version(at:)`, reads its bytes, never its date.
- `url()` is unchanged: a name, with nothing made. Callers write their own
  files there, which are dated when written, or make folders of their own.
  Its documentation now says a bare `url()` filled by a copy keeps its
  source's date and can be swept.

`read(path:into:)` is not changed. It must keep the source's modification
date in the caller's destination: the iOS app dates a deck pull by the date
of the copy read. That constraint is why the fix is where the scratch is made
and not where it is filled.

Rejected:

- `url()` returning `folder/file`. Every caller that removes what `url()`
  named would leave an empty folder behind, `url()` would gain a side effect
  where it is now a name, and the iOS app's own staging, which already makes
  a folder at a `url()`, would nest a folder in a folder and leak the outer
  one.
- Touching the copy to now after it is filled. Not in the store, because
  `read(path:into:)` must keep the date. Not at the read sites either: an
  installer copies the scratch into the library, so a re-dated scratch would
  re-date the installed file, and there is still a moment between the copy
  and the touch when the file is old and at a scratch name.
- Changing the sweeper to finish before the first sync. It runs beside the
  first sync on purpose, so a phone with hundreds of megabytes left over does
  not wait for them to go before it syncs.

## Consequences

- The iOS app's dated read (`ICloudModuleStorage`) already makes its own
  folder at a `url()` and reads into a file in it, which is what `with` now
  does. Its staging is redundant with `with` and stays correct as it is: it
  can become a `with` when that code is next touched.
- A pass killed partway leaves a `lamp-sync-` folder rather than a file. The
  sweep's rule takes folders as it takes files, and a sibling a body makes
  beside its file (the format-four move's `.sqlite`) now goes with the
  folder.
- A suggested follow-up in the iOS app: judge an entry by
  `addedToDirectoryDate` rather than its modification date. A copy is added
  when it is made, whatever date it keeps, so that would hold for scratch
  names core does not make. It is sound hardening, but it is in another
  repository and not needed for this.

## What review found

The first version re-dated a conflict version's copy without asking what it
was. A provider may name a symbolic link, which `copyItem` copies as a link,
so re-dating it re-dated the file it pointed to, outside the scratch. Codex's
review caught it, and a test confirmed it: the copy is now judged without
following it, and anything but an ordinary file is refused as an unsafe path
(`aVersionThatIsALinkIsRefusedAndItsTargetLeftAlone`). The same review found
that the upload sweep test leaned on a clone keeping the date, where a volume
that cannot clone copies byte by byte and dates the copy now. The test now
dates the copy before the launch itself, and checks the clone separately
where the volume clones.

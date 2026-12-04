# 0151. The Mac offers a book's or commentary's media files in its export, from core's dry run

Status: Accepted, 2026-12-03. Mac 35aee5ac..09c08b5c on main (on dece2452; rebased from c44f34e7..7eadf2a9; Codex round 1 fixed in the last commit, loop closed), M2 of the media-carrying lamp plan, on core's C4b (core 8de8c3ad, records 0148 and 0149). The owner has not yet seen the sheet itself; no test runs SwiftUI. (Held by `ModuleMediaExportTests`.)

## Context

Core's C4b gives the library two calls. `mediaToCarry(moduleID:)` is a dry
run: it counts the files an export would carry, their bytes, the named files
not here, and the files here an import would refuse, and it throws wherever
the export would. `exportModuleCarryingMedia(moduleID:to:)` writes the
`.lamp` with a `module_media` table, off the library's actor, to a scratch
copy it reads back before moving it into place. Owner decisions: books and
commentaries only (D2); the Mac exports and the phone doesn't (D3).

The Mac's Export sheet (`ModuleExportWizard`) offered the stored `.lamp` or
Markdown, and nothing for media.

## Decision

- **Offered only where the dry run says it would work.** For an installed
  book or commentary exported as `.lamp`, the sheet asks core's dry run off
  the main thread (on the library's actor, in a task keyed by
  `dryRunKey`, whose answer `SheetState` drops if the selection moved on)
  and shows "Counting…" meanwhile. A Markdown export, or any other kind, is
  not counted at all: the count holds the library's actor, which a
  Markdown export needs. `LampExportWithMedia.offer` reads the answer:
  files to carry within the import's limits offer an "Include media files"
  toggle with "314 files, 57 MB" (ByteCountFormatter, file style), and a
  line each for named files not here and for files here an import would
  refuse. Over the limits, nothing to carry, or a throw, the sheet offers
  only the plain export, with a short reason where it helps (over the
  limits, not UTF-8, none of the named files here, every file here one an
  import would refuse, or "couldn't read which media files it names"); a
  kind that carries no media says nothing.
- **A throw is "plain only", never an error.** Core throws from the dry run
  wherever the export would (a kind with no media, text not UTF-8, an ID or
  schema an install refuses, a missing stored `.lamp`), so the sheet never
  offers an export it knows will fail, and never alarms anyone about a dry
  run.
- **The toggle starts on wherever it is offered** (owner, 2026-12-03).
  Off, Export writes exactly what it wrote before: the plain path is
  untouched.
- **On, Export calls `exportModuleCarryingMedia`** through
  `LampExportWithMedia.export`, shows a busy line ("Exporting with media
  files…") with Cancel and dismissal disabled, and then says in the footer,
  with Done, what core's final count says it carried and left out ("Exported
  “X” with 312 media files, 57 MB; 2 named files weren't in this library.",
  plan D9), not the dry run's preview: a file gone meanwhile is said. It
  does not close at once as the plain export does.
- **The export running is held apart from the selection**
  (`LampExportWithMedia.SheetState`). A library refresh can change the
  choices, or remove the module, during a long export; the sheet stays
  busy, Cancel stays off, and the result is still reported.
- **Counts and sizes in the user's locale** (number and byte-count format
  styles). The functions take a locale, so the tests name `en_US` and read
  the same on any Mac.
- **Each export error in plain words** (`LampExportWithMedia.failure`):
  each `LampModuleMedia.ExportError`, `invalidFileExtension` and
  `moduleTooLarge`; anything else is core's own sentence (an export into the
  library: "Choose a place outside Lamp's library…").
- **"Media files", as M1 (0146) says them**: core counts files by path, not
  by type.
- **M1's room gate is removed.** Core's free-space check now takes the
  larger of `volumeAvailableCapacityForImportantUsage` and
  `volumeAvailableCapacity`, so a runner reporting 0 for the first no longer
  refuses an install, and the three M1 tests gated on
  `ModuleMediaFixture.reportsRoomForAnInstall` run everywhere (0146's
  Consequences describe the gate as it was).

## Consequences

- The sheet's decisions live in `LampExportWithMedia` (Mac support), which
  the tests drive: the offer rule, the dry-run key, the sheet's state and
  the words as pure functions, and real exports from one throwaway library
  installed into a second (a book and a commentary, every media file byte
  for byte; a file removed between the dry run and the export, said as not
  here). The SwiftUI sheet itself is not run by a test.
- Turning it on by default makes every such export larger: up to
  `LampModuleMedia.largestTotal` (4 GiB) for a module at the limit.
- The dry run holds the library's actor while it reads the module's media
  list and stats its files. For a few hundred files that is short; reads
  queue behind it meanwhile.
- No progress fraction: core's export reports none, so a large export shows
  a busy line, not a bar.

## Rejected

- **A third format beside `.lamp` and Markdown.** Media is a choice within
  `.lamp`, for two kinds only; as a format it would appear for every kind
  (core rejected the same for `LampModuleExportFormat`, 0149).
- **The toggle off by default** (the first draft). The owner chose on:
  someone exporting a book with pictures means it to arrive with them.
- **Offering the export and letting it fail** where the dry run throws or is
  over the limits: the sheet knows already.
- **Showing the dry run's error as an alert.** A dry run that throws means
  only that the plain export is the one to offer.

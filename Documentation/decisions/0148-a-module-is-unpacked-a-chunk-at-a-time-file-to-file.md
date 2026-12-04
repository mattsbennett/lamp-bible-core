# 0148. A module is unpacked a chunk at a time, file to file

Status: Accepted (core, C1 and C2 of the media-carrying lamp plan,
`../MediaCarryingLampPlan.md`, in f62970c5, 609bd1fa and cd9add65 with their
review fixes; held by `LampZlibTests`, `LampStreamedInstallTests` and
`LampModuleCompilerTests.aRebuildReplacesTheModuleAndLeavesNothingBeside`,
measured by `LampStreamingMeasurementTests` through
`Scripts/measure-streaming.sh`).

## Context

Every `.lamp` read in core went through memory whole. `install(from:)`
mapped the file and expanded it with `NSData.decompressed(using: .zlib)`,
then wrote the database out with `.atomic`. The bundled archive was expanded
the same way on the first read after a change, and the compiler compressed
and verified a finished database in memory: `RichModulesPlan.md` records a
1 GB peak producing NIC's `.lamp`. A module carrying its own pictures
(0149) is larger than anything before it. A phone, or a Mac reading the
bundle while a pass runs, has no room for a module and its expansion at
once.

## Decision

`LampZlib.decompress(fileAt:to:maximumBytes:)` reads the source through a
descriptor, never a mapping, and writes the output 1 MiB at a time through
`compression_stream`. It refuses an output larger than `maximumBytes`
(`LampZlib.largestModule`, 6 GiB, the plan's D4), a source that is not a
regular file, and an output that is the source by any name. A truncated or
damaged source leaves no output behind. `compress(fileAt:to:)` writes the
same bytes `NSData` did, so no module's digest moves.

- **Install.** The source is copied to a staging folder at the library's
  root, `.lamp-import-staging/<uuid>`, unpacked there, checked, and each file
  put in place by one `rename(2)`. With no media table the stored `.lamp` is
  the source byte for byte. Staging is never inside `Modules` or
  `Databases`: sync reads those folders' dates, and a module that failed to
  install would otherwise move them on every pass and start the next one, the
  loop 0095 records for pictures. A folder left by an install that died is
  cleared by the next install once it is a day old.
- **The bundle** and a personal devotional's candidates unpack to a file the
  same way.
- **The compiler** packs beside its destination into a short-named partial,
  checks it by the digest of a streamed unpack against the database's, and
  renames it into place.

Release, median of five, one process per run, on this Mac with nothing else
building, before (3751f0bf) and after C2:

| Case | Before | After |
|---|---|---|
| Bundle, 130 MB archive | 4,327 ms, peak 797.5 MiB | 1,312 ms, peak 26.1 MiB |
| Install NIC | 2,330 ms, peak 392.6 MiB | 952 ms, peak 26.1 MiB |
| Install ESVSB | 359 ms, peak 84.1 MiB | 128 ms, peak 26.0 MiB |
| Install, 400 MiB of pictures | 1,872 ms, peak 426.8 MiB | 259 ms, peak 26.0 MiB |
| Compile NIC | 7,787 ms, peak 470.9 MiB | 6,737 ms, peak 25.0 MiB |

Each process starts at about 14 MiB. The fourth case is a synthetic: a small
book with 400 files of 1 MiB of seeded random bytes in a `module_media`
table. Its "after" was taken at C2, when the table was carried through
unplaced; placing its pictures is 0149's.

## Consequences

- A test of a footprint has to measure what is allocated, not the process's
  peak: freed memory is reused, so a bound on the peak passed with the
  in-memory expansion still in place. `LampZlibTests` bounds an unpack of
  64 MiB and the staging test of 0149 a blob of 64 MiB, each by
  `malloc_zone_statistics`, under half the size. Each was checked to fail
  with the old code.
- The install is still on the library's actor, so a long install stalls
  every read meanwhile. Moving the heavy work off it is a follow-up.
- Untested: a library whose `Modules` or `Databases` is on another volume
  than its root (staging then copies beside the destination), and the 6 GiB
  cap on a real module. Each needs a second volume or a file too large for a
  test.

## Rejected

- **Staging in `Databases/`**, beside the destination. One rename, but a
  failed install would move a folder sync watches; see above.
- **Mapping the source.** A mapped file truncated while it is read is a
  `SIGBUS`, not an error (0012).
- **Recompressing the stored module.** The source's bytes are kept: a
  recompress changes nothing a reader sees and would change the digest of a
  file another device published.

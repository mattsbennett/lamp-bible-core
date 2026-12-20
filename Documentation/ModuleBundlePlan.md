# Module bundle plan: one file for several modules

The owner approved this on 2026-12-19. Sharing two or more modules from the
phone sent one `.lamp` per module, and AirDrop left them all in the
recipient's Downloads, to be opened one at a time. A module bundle
(`.lampbundle`) is one file holding several `.lamp` files. Opening one imports
every module in it with one summary, on the phone and the Mac. A single module
still shares as a plain `.lamp`, which older builds open.

Planned by Fable from the three repos at core 0e4b3e60, phone d1b8d41 and
Mac 7ecf5f69. Claims checked against the code before work began.

## The format

- A zip whose entries are the `.lamp` files, stored (method 0), at the top
  level, in share order. No manifest: every importer names a module by what it
  holds, so a manifest would be a second, untrusted account of the same thing.
  An entry with a safe name that isn't `<id>.lamp` is skipped and counted
  ("N items need a newer Lamp"), never written to disk.
- Canonical layout only. Entries run contiguously from offset 0, then the
  central directory, then a 22-byte end record that ends the file. Stored only:
  no encryption, no data descriptor, no extra fields, no comments, and each
  local header agrees with its directory record. The reader accepts exactly
  what the writer writes, so a bundle never unpacks to more than its own size.
- No ZIP64. The whole bundle up to its directory stays under 4 GiB, with at
  most `mostMembers` entries. A bundle that needs more is refused as made by a
  newer Lamp.
- Each member's CRC-32 is checked on unpack. A `.lamp` is raw DEFLATE with no
  checksum of its own, so the bundle's CRC adds real integrity. CRC-32 is a
  small pure-Swift table, one path on every platform.
- Fixed dates in the headers, so the same members give the same bytes
  everywhere.
- Member names: `<stem>.lamp`, the stem passing `LampModuleIdentifier.isValid`,
  at most 255 UTF-8 bytes. A byte-identical name later in the list becomes
  `<stem>-2.lamp` (a plan and its quiz can share an ID).
- File name: `<series name>.lampbundle` for a series, `N Modules.lampbundle`
  for a multi-select; core cleans the title.
- Type `com.neus.lamp-bible.lampbundle`, MIME
  `application/vnd.lamp-bible.bundle`, exported by both apps. It conforms as
  `.lamp` does (`public.data` + `public.content` on the phone, `public.data` on
  the Mac), not to `public.zip-archive`, so Files and AirDrop offer Lamp rather
  than unzipping it. Unverified until a device check.
- Classified by extension only. A shared writing's `.lamp` can itself be a zip,
  so nothing sniffs for zip magic.
- "Module bundle" in the glossary, kept apart from "Bundled modules" and the
  sync settings bundle. The type is `LampModuleBundle`.

## Decisions taken

- A batch that won't fit (over 4 GiB, or more than `mostMembers`) falls back
  to separate files, as before, rather than refusing.
- Unpacking is eager and all-or-nothing: one bad member refuses the whole
  bundle. Receiving costs about one extra copy of the bundle on disk until the
  import ends.
- Both apps open bundles (items 4–7) before the phone sends them (item 8), so
  no build sends a file it can't open. Devices get 4–7 before or with 8.
- The Mac opens bundles but doesn't write them: its export is one module to
  one save panel, and a multi-module Mac export would be new UI.

## Items

1. **Core: format, names, limits, CRC-32, writer.** `LampModuleBundle`
   (extension, type, `mostMembers`, `isBundle`, `filename(titled:)`,
   `isMemberName`, `holds(byteCounts:)`, `write(_:to:afterEach:)`) and
   `LampCRC32`. Streams through file descriptors with one 1 MiB buffer and
   patches each CRC with `pwrite`. The destination is created with `O_EXCL`,
   and any failure unlinks it. Nothing calls it yet. Decision record and
   glossary entry.
2. **Core: one parser of zip directory records.** `LampZipArchive.CentralRecord`
   shared by the Bible-zip reader and the bundle reader, after pinning tests
   for extra fields, comments, encrypted entries and ZIP64 markers.
3. **Core: the reader.** `LampModuleBundle.Contents(fileAt:)` reads only the
   end record and directory. `unpack(into:)` writes each member to
   `<folder>/<position>/<name>` and checks CRCs. `ReadError` wording is shared
   by both apps. Paragraph in `Architecture.md`. Full suite, Linux check,
   push.
4. **Mac: open a bundle.** Info.plist type and document type. A bundle routes
   to `.installModules`, never `.readBible`. Its members are unpacked off the
   main actor into `tmp/lamp-bundle-<UUID>` and installed through the
   unchanged loop.
5. **Phone: the import queue takes a container's members.** A new outcome,
   `.unpacked([URL], keeping:note:)`, hands members out in the bundle's place.
   Reservations stay valid, and the keeper owns the unpack folder until the
   batch is reported.
6. **Phone: open a bundle.** Info.plist type; `DeepLinkManager.isModuleFile`
   accepts it; `ModuleBundleImport.swift` unpacks under scoped access, off the
   main actor.
7. **Phone: the Modules import picker takes a bundle.**
8. **Phone: sharing two or more modules sends one bundle,** from series rows
   and multi-select. Then AirDrop phone to phone and phone to Mac, and a tap in
   Files, on devices.

## Not verified yet

- AirDrop and Files behaviour behind the conformance choice.
- Whether pure-Swift CRC-32 is fast enough on a gigabyte. Measure in Release.
